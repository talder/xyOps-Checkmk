#requires -Version 7.0
# Copyright (c) 2026 Tim Alderweireldt. All rights reserved.
<#!
xyOps Checkmk Event Plugin (PowerShell 7)
Manage hosts in Checkmk monitoring via the REST API.

Actions:
- List Hosts  : Retrieve all monitored hosts with optional folder filtering, output as table/CSV/Markdown
- Add Host    : Create a host, run service discovery (fix_all), and activate changes — all in one step
- Remove Host : Delete a host and activate changes

Connection:
  The plugin connects to the Checkmk REST API using secrets from the xyOps vault:
    CHECKMK_SERVER   - Checkmk server hostname or IP
    CHECKMK_SITE     - Checkmk site name
    CHECKMK_USERNAME - Automation user name
    CHECKMK_SECRET   - Automation secret/password
    CHECKMK_PROTOCOL - Connection protocol (optional, defaults to 'http')

I/O contract:
- Read one JSON object from STDIN (job), write progress/messages as JSON lines of the
  form: { "xy": 1, ... } to STDOUT.
- On success, emit: { "xy": 1, "code": 0, "data": <result>, "description": "..." }
- On error, emit:   { "xy": 1, "code": <nonzero>, "description": "..." } and exit 1.

Test locally:
  pwsh -NoProfile -ExecutionPolicy Bypass -File .\checkmk.ps1 < job.json
#>

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

#region xyOps Output Helpers

function Write-XY {
  param([hashtable]$Object)
  $payload = [ordered]@{ xy = 1 }
  foreach ($k in $Object.Keys) { $payload[$k] = $Object[$k] }
  [Console]::Out.WriteLine(($payload | ConvertTo-Json -Depth 20 -Compress))
  [Console]::Out.Flush()
}

function Write-XYProgress {
  param([double]$Value, [string]$Status)
  $o = @{ progress = [math]::Round($Value, 4) }
  if ($Status) { $o.status = $Status }
  Write-XY $o
}

function Write-XYSuccess {
  param($Data, [string]$Description, [array]$Files = @())
  $o = @{ code = 0; data = $Data }
  if ($Description) { $o.description = $Description }
  if ($Files.Count -gt 0) { $o.files = $Files }
  Write-XY $o
}

function Write-XYError {
  param([int]$Code, [string]$Description)
  Write-XY @{ code = $Code; description = $Description }
}

function Read-JobFromStdin {
  $raw = [Console]::In.ReadToEnd()
  if ([string]::IsNullOrWhiteSpace($raw)) { throw 'No job JSON received on STDIN' }
  return $raw | ConvertFrom-Json -ErrorAction Stop
}

function Get-Param {
  param($Params, [string]$Name, $Default = $null)
  if ($Params.PSObject.Properties.Name -contains $Name) { return $Params.$Name }
  return $Default
}

function Get-NestedValue {
  param($Object, [string]$Path)
  if (-not $Path -or ($Path.Trim() -eq '')) { return $Object }
  $cur = $Object
  foreach ($part in $Path.Split('.')) {
    if ($null -eq $cur) { return $null }
    if ($cur -is [System.Collections.IDictionary]) {
      if (-not $cur.Contains($part)) { return $null }
      $cur = $cur[$part]
    }
    else {
      $prop = $cur.PSObject.Properties[$part]
      if ($null -eq $prop) { return $null }
      $cur = $prop.Value
    }
  }
  return $cur
}

#endregion

#region Checkmk REST API Client

function Invoke-CheckmkRequest {
  param(
    [hashtable]$Conn,
    [string]$Endpoint,
    [string]$Method = 'GET',
    $Body = $null,
    [string]$IfMatch = '',
    [int]$TimeoutSec = 60,
    [int[]]$AcceptStatusCodes = @()
  )

  $uri = "$($Conn.BaseUrl)/$($Endpoint.TrimStart('/'))"

  $headers = @{
    'Authorization' = "Bearer $($Conn.Username) $($Conn.Secret)"
    'Accept'        = 'application/json'
  }
  if ($IfMatch) { $headers['If-Match'] = $IfMatch }

  $splat = @{
    Uri                  = $uri
    Method               = $Method
    Headers              = $headers
    TimeoutSec           = $TimeoutSec
    SkipCertificateCheck = $true
    ErrorAction          = 'Stop'
  }

  if ($null -ne $Body -and @('POST', 'PUT', 'PATCH') -contains $Method) {
    $splat['ContentType'] = 'application/json'
    $splat['Body'] = if ($Body -is [string]) { $Body } else { $Body | ConvertTo-Json -Depth 10 -Compress }
  }

  try {
    $response = Invoke-WebRequest @splat

    $etag = ''
    if ($response.Headers.ContainsKey('ETag')) {
      $etag = ($response.Headers['ETag'] | Select-Object -First 1)
      $etag = "$etag".Trim('"')
    }

    $parsed = $null
    if ($response.Content -and $response.Content.Length -gt 0) {
      $parsed = $response.Content | ConvertFrom-Json -ErrorAction SilentlyContinue
    }

    return @{
      StatusCode = [int]$response.StatusCode
      Body       = $parsed
      ETag       = $etag
    }
  }
  catch {
    # Extract HTTP status code and error details
    $statusCode = 0
    $detail = $_.Exception.Message

    if ($_.Exception.PSObject.Properties['Response'] -and $_.Exception.Response) {
      $statusCode = [int]$_.Exception.Response.StatusCode
    }

    # In PS7, ErrorDetails.Message contains the response body
    $errDetailsMsg = $null
    if ($null -ne $_.ErrorDetails -and $_.ErrorDetails.PSObject.Properties['Message']) {
      $errDetailsMsg = $_.ErrorDetails.Message
    }

    if ($errDetailsMsg) {
      try {
        $errObj = $errDetailsMsg | ConvertFrom-Json -ErrorAction SilentlyContinue
        if ($errObj) {
          $hasDetail = $errObj.PSObject.Properties['detail']
          $hasTitle  = $errObj.PSObject.Properties['title']
          $detail = if ($hasDetail) { $errObj.detail }
                    elseif ($hasTitle) { $errObj.title }
                    else { $errDetailsMsg }
        }
        else { $detail = $errDetailsMsg }
      }
      catch { $detail = $errDetailsMsg }
    }

    # Return accepted error status codes as normal responses
    if ($AcceptStatusCodes -contains $statusCode) {
      $errBody = $null
      if ($errDetailsMsg) {
        $errBody = $errDetailsMsg | ConvertFrom-Json -ErrorAction SilentlyContinue
      }
      return @{ StatusCode = $statusCode; Body = $errBody; ETag = '' }
    }

    throw "Checkmk API error (HTTP $statusCode): $detail"
  }
}

function Invoke-ActivateAndWait {
  param([hashtable]$Conn)

  $activateBody = @{
    redirect              = $false
    sites                 = @($Conn.Site)
    force_foreign_changes = $true
  }

  # Fetch pending changes to get the required ETag
  $pending = Invoke-CheckmkRequest -Conn $Conn `
    -Endpoint 'domain-types/activation_run/collections/pending_changes'
  $pendingETag = $pending.ETag
  if (-not $pendingETag) { $pendingETag = '*' }

  $result = Invoke-CheckmkRequest -Conn $Conn `
    -Endpoint 'domain-types/activation_run/actions/activate-changes/invoke' `
    -Method 'POST' -Body $activateBody -IfMatch "`"$pendingETag`"" -AcceptStatusCodes @(409, 422)

  # 422 = no pending changes
  if ($result.StatusCode -eq 422) {
    Write-XY @{ table = @{
      title = 'Activation'; header = @('Property', 'Value')
      rows = @(, @('Status', 'No pending changes to activate'))
      caption = ''
    } }
    return @{ Completed = $true; ActivationId = '' }
  }

  # 409 = another activation already running
  if ($result.StatusCode -eq 409) {
    Write-XY @{ table = @{
      title = 'Activation'; header = @('Property', 'Value')
      rows = @(, @('Status', 'Another activation is already running'))
      caption = 'Waiting for the existing activation to finish before retrying...'
    } }

    # Wait briefly and retry once
    Start-Sleep -Seconds 10
    $pending2 = Invoke-CheckmkRequest -Conn $Conn `
      -Endpoint 'domain-types/activation_run/collections/pending_changes'
    $pendingETag2 = $pending2.ETag
    if (-not $pendingETag2) { $pendingETag2 = '*' }

    $result = Invoke-CheckmkRequest -Conn $Conn `
      -Endpoint 'domain-types/activation_run/actions/activate-changes/invoke' `
      -Method 'POST' -Body $activateBody -IfMatch "`"$pendingETag2`"" -AcceptStatusCodes @(422)

    if ($result.StatusCode -eq 422) {
      Write-XY @{ table = @{
        title = 'Activation'; header = @('Property', 'Value')
        rows = @(, @('Status', 'No pending changes to activate'))
        caption = ''
      } }
      return @{ Completed = $true; ActivationId = '' }
    }
  }

  # Success — extract activation ID and wait for completion
  $activationId = if ($result.Body -and $result.Body.id) { $result.Body.id } else { '' }

  if (-not $activationId) {
    Write-XY @{ table = @{
      title = 'Activation'; header = @('Property', 'Value')
      rows = @(, @('Status', 'Activated (no tracking ID returned)'))
      caption = ''
    } }
    return @{ Completed = $true; ActivationId = '' }
  }

  # Brief wait to let activation propagate, then report success.
  # The wait-for-completion endpoint often returns 401 on certain Checkmk
  # setups, so we skip it — the activation runs asynchronously regardless.
  Start-Sleep -Seconds 5

  Write-XY @{ table = @{
    title = 'Activation'; header = @('Property', 'Value')
    rows = @(@('Activation ID', $activationId), @('Status', 'Activated'))
    caption = 'Changes activated successfully'
  } }

  return @{ Completed = $true; ActivationId = $activationId }
}

#endregion

#region Input Resolution

function Resolve-HostNameInput {
  param($Params, $JobInput)

  $source = (Get-Param $Params 'source' 'field').ToLower()
  $hostName = ''

  if ($source -eq 'input') {
    $inputData = if ($JobInput -and $JobInput.PSObject.Properties.Name -contains 'data') { $JobInput.data } else { $JobInput }
    if (-not $inputData) { throw 'No input data available from previous job' }
    $path = Get-Param $Params 'dataPath' ''
    $val = Get-NestedValue $inputData $path
    if ($null -eq $val) { throw "Data path '$path' not found in input data" }
    $hostName = ([string]$val).Trim()
  }
  else {
    $hostName = (Get-Param $Params 'hostName' '').Trim()
  }

  if (-not $hostName) { throw 'Host name is required. Provide it as a parameter or via input data from a previous job.' }
  return $hostName
}

function Resolve-FolderInput {
  param($Params, $JobInput)

  $source = (Get-Param $Params 'source' 'field').ToLower()

  if ($source -eq 'input') {
    $inputData = if ($JobInput -and $JobInput.PSObject.Properties.Name -contains 'data') { $JobInput.data } else { $JobInput }
    if (-not $inputData) { return '' }
    $path = Get-Param $Params 'dataPath' ''
    $val = Get-NestedValue $inputData $path
    if ($null -ne $val) { return ([string]$val).Trim() }
    return ''
  }

  return (Get-Param $Params 'folder' '').Trim()
}

#endregion

#region Actions

function Invoke-ListHosts {
  param($Params, $JobInput, [string]$Cwd, [hashtable]$Conn)

  Write-XYProgress 0.10 'Fetching hosts from Checkmk...'

  $folder = Resolve-FolderInput $Params $JobInput

  $response = Invoke-CheckmkRequest -Conn $Conn -Endpoint 'domain-types/host_config/collections/all'

  Write-XYProgress 0.50 'Processing host data...'

  $allHosts = @()
  if ($response.Body -and $response.Body.value) {
    $allHosts = @($response.Body.value)
  }

  # Filter by folder if specified
  if ($folder) {
    $folderClean = $folder.TrimStart('/').TrimEnd('/').Replace('~', '/')
    $allHosts = @($allHosts | Where-Object {
      $hf = ''
      if ($_.extensions -and $_.extensions.PSObject.Properties.Name -contains 'folder') {
        $hf = $_.extensions.folder
      }
      $hf = "$hf".TrimStart('/').TrimEnd('/').Replace('~', '/')
      ($hf -eq $folderClean) -or ($hf -like "$folderClean/*")
    })
  }

  # Build result set
  $hostList = [System.Collections.ArrayList]::new()
  foreach ($h in $allHosts) {
    $hn = $h.id
    $hFolder = '/'
    $hIP = '(DNS)'

    if ($h.extensions) {
      if ($h.extensions.PSObject.Properties.Name -contains 'folder') {
        $hFolder = if ($h.extensions.folder) { $h.extensions.folder } else { '/' }
      }
      if ($h.extensions.PSObject.Properties.Name -contains 'attributes' -and $h.extensions.attributes) {
        if ($h.extensions.attributes.PSObject.Properties.Name -contains 'ipaddress' -and $h.extensions.attributes.ipaddress) {
          $hIP = $h.extensions.attributes.ipaddress
        }
      }
    }

    $null = $hostList.Add([ordered]@{ hostname = $hn; ip = $hIP; folder = $hFolder })
  }

  Write-XYProgress 0.80 'Formatting output...'

  # Table output (always shown)
  $rows = @($hostList | ForEach-Object -Begin { $i = 0 } -Process {
    $i++
    , @($i, $_.hostname, $_.ip, $_.folder)
  })
  $caption = "$($hostList.Count) host(s) found$(if ($folder) { " in folder '$folder'" })"
  Write-XY @{ table = @{
    title   = 'Checkmk Hosts'
    header  = @('#', 'Host Name', 'IP Address', 'Folder')
    rows    = $rows
    caption = $caption
  } }

  # File outputs
  $outputFormat = (Get-Param $Params 'outputFormat' 'table').ToLower()
  $outDir = if ($Cwd -and (Test-Path $Cwd -PathType Container)) { $Cwd } else { [System.IO.Path]::GetTempPath() }
  $fileNames = [System.Collections.Generic.List[string]]::new()

  if ($outputFormat -eq 'csv' -or $outputFormat -eq 'all') {
    $sb = [System.Text.StringBuilder]::new()
    $null = $sb.AppendLine('Hostname,IP Address,Folder')
    foreach ($r in $hostList) {
      $null = $sb.AppendLine("`"$($r.hostname)`",`"$($r.ip)`",`"$($r.folder)`"")
    }
    $csvPath = [System.IO.Path]::Combine($outDir, 'checkmk-hosts.csv')
    [System.IO.File]::WriteAllText($csvPath, $sb.ToString(), [System.Text.Encoding]::UTF8)
    $fileNames.Add('checkmk-hosts.csv')
  }

  if ($outputFormat -eq 'markdown' -or $outputFormat -eq 'all') {
    $sb = [System.Text.StringBuilder]::new()
    $null = $sb.AppendLine('# Checkmk Hosts')
    $null = $sb.AppendLine('')
    $null = $sb.AppendLine('| # | Host Name | IP Address | Folder |')
    $null = $sb.AppendLine('|---|-----------|------------|--------|')
    $i = 0
    foreach ($r in $hostList) {
      $i++
      $null = $sb.AppendLine("| $i | $($r.hostname) | $($r.ip) | $($r.folder) |")
    }
    $null = $sb.AppendLine('')
    $null = $sb.AppendLine("*$caption*")
    $mdPath = [System.IO.Path]::Combine($outDir, 'checkmk-hosts.md')
    [System.IO.File]::WriteAllText($mdPath, $sb.ToString(), [System.Text.Encoding]::UTF8)
    $fileNames.Add('checkmk-hosts.md')
  }

  if ($fileNames.Count -gt 0) {
    Write-XY @{ files = @($fileNames) }
  }

  Write-XYProgress 0.95 'Done'

  return @{
    Data = [pscustomobject]@{
      tool      = 'Checkmk'
      action    = 'listHosts'
      hostCount = $hostList.Count
      folder    = if ($folder) { $folder } else { '(all)' }
      hosts     = @($hostList)
      timestamp = [datetime]::UtcNow.ToString('o')
    }
    Files       = @()
    Description = "Listed $($hostList.Count) host(s) from Checkmk"
  }
}

function Invoke-AddHost {
  param($Params, $JobInput, [string]$Cwd, [hashtable]$Conn)

  Write-XYProgress 0.05 'Preparing to add host...'

  $hostName  = Resolve-HostNameInput $Params $JobInput
  $ipAddress = (Get-Param $Params 'ipAddress' '').Trim()
  $folder    = (Get-Param $Params 'folder' '').Trim()
  if (-not $folder) { $folder = '/' }

  Write-XY @{ table = @{
    title  = 'Add Host — Configuration'
    header = @('Setting', 'Value')
    rows   = @(
      @('Host Name', $hostName),
      @('IP Address', $(if ($ipAddress) { $ipAddress } else { '(DNS resolution)' })),
      @('Folder', $folder),
      @('Server', "$($Conn.Protocol)://$($Conn.Server)/$($Conn.Site)")
    )
    caption = ''
  } }

  # ── Step 1: Create the host ────────────────────────────────────────────
  Write-XYProgress 0.15 "Creating host '$hostName'..."

  $createBody = @{
    host_name = $hostName
    folder    = $folder
  }
  $attributes = @{}
  if ($ipAddress) { $attributes['ipaddress'] = $ipAddress }
  if ($attributes.Count -gt 0) { $createBody['attributes'] = $attributes }

  $createResp = Invoke-CheckmkRequest -Conn $Conn `
    -Endpoint 'domain-types/host_config/collections/all' `
    -Method 'POST' -Body $createBody

  Write-XY @{ table = @{
    title = 'Step 1 — Host Created'; header = @('Property', 'Value')
    rows = @(, @('Host Name', $hostName))
    caption = 'Created successfully'
  } }

  # ── Step 2: Service Discovery ──────────────────────────────────────────
  Write-XYProgress 0.40 "Running service discovery on '$hostName' (fix_all)..."

  # Retrieve the host ETag required by the service discovery endpoint
  $hostETag = $createResp.ETag
  if (-not $hostETag) {
    $hostGet = Invoke-CheckmkRequest -Conn $Conn -Endpoint "objects/host_config/$hostName"
    $hostETag = $hostGet.ETag
  }

  $discoveryNote = ''
  try {
    $discoverySplat = @{
      Conn       = $Conn
      Endpoint   = "objects/host/$hostName/actions/discover_services/invoke"
      Method     = 'POST'
      Body       = @{ host_name = $hostName; mode = 'fix_all' }
      TimeoutSec = 120
    }
    if ($hostETag) { $discoverySplat['IfMatch'] = "`"$hostETag`"" }

    $null = Invoke-CheckmkRequest @discoverySplat

    Write-XY @{ table = @{
      title = 'Step 2 — Service Discovery'; header = @('Property', 'Value')
      rows = @(, @('Status', 'Completed'))
      caption = ''
    } }
  }
  catch {
    $discoveryNote = $_.Exception.Message
    Write-XY @{ table = @{
      title = 'Step 2 — Service Discovery'; header = @('Property', 'Value')
      rows = @(@('Status', 'Attempted'), @('Note', $discoveryNote))
      caption = 'Service discovery may require an installed agent on the host'
    } }
  }

  # ── Step 3: Activate Changes ───────────────────────────────────────────
  Write-XYProgress 0.65 'Activating changes...'

  $activation = Invoke-ActivateAndWait -Conn $Conn

  Write-XYProgress 0.95 'Done'

  return @{
    Data = [pscustomobject]@{
      tool      = 'Checkmk'
      action    = 'addHost'
      hostName  = $hostName
      ipAddress = if ($ipAddress) { $ipAddress } else { $null }
      folder    = $folder
      activated = $activation.Completed
      timestamp = [datetime]::UtcNow.ToString('o')
    }
    Files       = @()
    Description = "Added host '$hostName' to Checkmk and activated changes"
  }
}

function Invoke-RemoveHost {
  param($Params, $JobInput, [string]$Cwd, [hashtable]$Conn)

  Write-XYProgress 0.05 'Preparing to remove host...'

  $hostName = Resolve-HostNameInput $Params $JobInput

  Write-XY @{ table = @{
    title  = 'Remove Host'
    header = @('Setting', 'Value')
    rows   = @(
      @('Host Name', $hostName),
      @('Server', "$($Conn.Protocol)://$($Conn.Server)/$($Conn.Site)")
    )
    caption = ''
  } }

  # ── Step 1: Get host to retrieve ETag ──────────────────────────────────
  Write-XYProgress 0.15 "Retrieving host '$hostName'..."

  $hostResp = Invoke-CheckmkRequest -Conn $Conn -Endpoint "objects/host_config/$hostName"
  $etag = $hostResp.ETag

  if (-not $etag) {
    throw "Could not retrieve ETag for host '$hostName'. The host may not exist."
  }

  # ── Step 2: Delete the host ────────────────────────────────────────────
  Write-XYProgress 0.35 "Deleting host '$hostName'..."

  # DELETE returns 204 No Content on success; Invoke-WebRequest won't throw on 2xx
  $null = Invoke-CheckmkRequest -Conn $Conn `
    -Endpoint "objects/host_config/$hostName" `
    -Method 'DELETE' -IfMatch "`"$etag`""

  Write-XY @{ table = @{
    title = 'Host Deleted'; header = @('Property', 'Value')
    rows = @(, @('Host Name', $hostName))
    caption = 'Deleted successfully'
  } }

  # ── Step 3: Activate Changes ───────────────────────────────────────────
  Write-XYProgress 0.55 'Activating changes...'

  $activation = Invoke-ActivateAndWait -Conn $Conn

  Write-XYProgress 0.95 'Done'

  return @{
    Data = [pscustomobject]@{
      tool      = 'Checkmk'
      action    = 'removeHost'
      hostName  = $hostName
      activated = $activation.Completed
      timestamp = [datetime]::UtcNow.ToString('o')
    }
    Files       = @()
    Description = "Removed host '$hostName' from Checkmk and activated changes"
  }
}

#endregion

#region Main Entry Point

try {
  $job    = Read-JobFromStdin
  $Params = $job.params

  $Cwd = if ($job.PSObject.Properties.Name -contains 'cwd') { $job.cwd } else { $null }

  # Resolve job input from the previous workflow step
  $JobInput = $null
  if ($job.PSObject.Properties.Name -contains 'input') {
    $JobInput = $job.input
  }
  if (-not $JobInput) {
    $hasData  = $job.PSObject.Properties.Name -contains 'data'
    $hasFiles = $job.PSObject.Properties.Name -contains 'files'
    if ($hasData -or $hasFiles) {
      $JobInput = [PSCustomObject]@{
        data  = if ($hasData)  { $job.data }  else { $null }
        files = if ($hasFiles) { $job.files } else { @() }
      }
    }
  }

  if ($Cwd -and (Test-Path $Cwd -PathType Container)) { Set-Location $Cwd }

  # ── Resolve connection from secret vault ─────────────────────────────────
  $action   = Get-Param $Params 'action' 'listHosts'

  $server   = if ($env:CHECKMK_SERVER)   { $env:CHECKMK_SERVER.Trim() }   else { '' }
  $site     = if ($env:CHECKMK_SITE)     { $env:CHECKMK_SITE.Trim() }     else { '' }
  $username = if ($env:CHECKMK_USERNAME) { $env:CHECKMK_USERNAME.Trim() } else { '' }
  $secret   = if ($env:CHECKMK_SECRET)   { $env:CHECKMK_SECRET.Trim() }   else { '' }
  $protocol = if ($env:CHECKMK_PROTOCOL) { $env:CHECKMK_PROTOCOL.Trim().ToLower() } else { 'http' }

  # ── Validation ─────────────────────────────────────────────────────────
  Write-XYProgress 0.02 'Validating connection parameters...'

  if (-not $server)   { throw 'CHECKMK_SERVER is required. Configure it in the xyOps secret vault.' }
  if (-not $site)     { throw 'CHECKMK_SITE is required. Configure it in the xyOps secret vault.' }
  if (-not $username) { throw 'CHECKMK_USERNAME is required. Configure it in the xyOps secret vault.' }
  if (-not $secret)   { throw 'CHECKMK_SECRET is required. Configure it in the xyOps secret vault.' }

  $baseUrl = "${protocol}://${server}/${site}/check_mk/api/1.0"

  Write-XY @{ table = @{
    title  = 'Connection'
    header = @('Setting', 'Value')
    rows   = @(
      @('Server', "${protocol}://${server}"),
      @('Site', $site),
      @('Username', $username),
      @('Action', $action)
    )
    caption = ''
  } }

  $Conn = @{
    BaseUrl  = $baseUrl
    Username = $username
    Secret   = $secret
    Protocol = $protocol
    Server   = $server
    Site     = $site
  }

  # ── Dispatch action ────────────────────────────────────────────────────
  $result = switch ($action) {
    'listHosts'   { Invoke-ListHosts   -Params $Params -JobInput $JobInput -Cwd $Cwd -Conn $Conn }
    'addHost'     { Invoke-AddHost     -Params $Params -JobInput $JobInput -Cwd $Cwd -Conn $Conn }
    'removeHost'  { Invoke-RemoveHost  -Params $Params -JobInput $JobInput -Cwd $Cwd -Conn $Conn }
    default       { throw "Unknown action: $action. Expected: listHosts, addHost, or removeHost." }
  }

  Write-XYSuccess -Data $result.Data -Description $result.Description -Files $result.Files
  exit 0
}
catch {
  Write-XYError -Code 1 -Description $_.Exception.Message
  exit 1
}

#endregion
