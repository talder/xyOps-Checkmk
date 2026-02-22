<p align="center"><img src="https://raw.githubusercontent.com/talder/xyOps-Checkmk/refs/heads/main/logo.png" height="108" alt="Logo"/></p>
<h1 align="center">xyOps Checkmk</h1>

# xyOps Checkmk Plugin

[![Version](https://img.shields.io/badge/version-1.0.0-blue.svg)](https://github.com/talder/xyOps-Checkmk/releases)
[![License: MIT](https://img.shields.io/badge/License-MIT-yellow.svg)](https://opensource.org/licenses/MIT)
[![PowerShell](https://img.shields.io/badge/PowerShell-7.0+-blue.svg)](https://github.com/PowerShell/PowerShell)
[![Checkmk](https://img.shields.io/badge/Checkmk-2.0+-15D1A0.svg?logo=data:image/svg+xml;base64,PHN2ZyB4bWxucz0iaHR0cDovL3d3dy53My5vcmcvMjAwMC9zdmciIHZpZXdCb3g9IjAgMCA4MDAgODAwIj48cGF0aCBmaWxsPSIjZmZmIiBkPSJNMTgyLjUsMjk1LjZ2MTI3LjVsMTU2LjMtMTAxdjI2Mi45bDYxLjYsMzUuNmw2MS42LTM1LjZWMzIyLjFsMTU2LjIsMTAxVjI5NS42TDQwMC40LDE1OUwxODIuNSwyOTUuNnogTTQwMC40LDE2bDMzMS45LDE5MnYzODRMNDAwLjQsNzg0TDY4LjUsNTkyVjIwOEw0MDAuNCwxNnoiLz48L3N2Zz4=)](https://checkmk.com/)
[![Platform](https://img.shields.io/badge/Platform-Linux%20%7C%20Windows%20%7C%20macOS-lightgrey.svg)]()

An xyOps Event Plugin for managing hosts in [Checkmk](https://checkmk.com/) monitoring via the REST API. List, add, and remove hosts — with automatic service discovery and change activation.

## Disclaimer

**USE AT YOUR OWN RISK.** This software is provided "as is", without warranty of any kind, express or implied. The author and contributors are not responsible for any damages, data loss, or other issues that may arise from the use of this software. Always test in non-production environments first.

---

## Table of Contents

- [Quick Start](#quick-start)
- [Installation](#installation)
- [Connection Setup](#connection-setup)
- [Tools Overview](#tools-overview)
- [List Hosts](#list-hosts)
- [Add Host](#add-host)
- [Remove Host](#remove-host)
- [Input Data (From Previous Job or Bucket)](#input-data-from-previous-job-or-bucket)
- [Output Data Reference](#output-data-reference)
- [Checkmk REST API Reference](#checkmk-rest-api-reference)
- [Troubleshooting](#troubleshooting)
- [Dependencies](#dependencies)
- [License](#license)
- [Version History](#version-history)

---

## Quick Start

1. Install the plugin in xyOps (copy to plugins directory or install from Marketplace)
2. Configure the Checkmk connection in the **xyOps Secret Vault** (see [Connection Setup](#connection-setup))
3. Add the Checkmk event to any job
4. Select an action (List Hosts, Add Host, or Remove Host)
5. Configure parameters and run the job

---

## Installation

### From xyOps Marketplace

1. Navigate to xyOps Marketplace
2. Search for "Checkmk"
3. Click Install

### Manual Installation

```bash
cd /opt/xyops/plugins
git clone https://github.com/talder/xyOps-Checkmk.git
```

---

## Connection Setup

The plugin connects to the Checkmk REST API using credentials stored in the **xyOps Secret Vault**. No connection fields are exposed in the UI — all authentication is vault-only.

### Required Vault Secrets

| Secret Name | Required | Description |
|-------------|----------|-------------|
| `CHECKMK_SERVER` | Yes | Checkmk server hostname or IP address (e.g., `checkmk.example.com`) |
| `CHECKMK_SITE` | Yes | Checkmk site name (e.g., `mysite`) |
| `CHECKMK_USERNAME` | Yes | Automation user name (e.g., `automation`) |
| `CHECKMK_SECRET` | Yes | Automation secret/password |
| `CHECKMK_PROTOCOL` | No | Connection protocol: `http` (default) or `https` |

### How to Configure

1. Open xyOps → **Settings** → **Secret Vault**
2. Add each secret listed above with the appropriate value
3. The plugin will automatically read these secrets at runtime

### Checkmk Automation User

The plugin requires a Checkmk **automation user** with sufficient permissions:

1. In Checkmk, navigate to **Setup** → **Users**
2. Create a new user or use an existing automation user
3. Set the **Authentication** to "Automation secret" and generate a secret
4. Ensure the user has the **Administrator** role (or a custom role with host management and activation permissions)

### API URL

The plugin constructs the API URL automatically:

```
<protocol>://<server>/<site>/check_mk/api/1.0/
```

Example: `https://checkmk.example.com/mysite/check_mk/api/1.0/`

> **Note:** SSL certificate verification is disabled (`SkipCertificateCheck`) to support self-signed certificates commonly used in internal environments.

---

## Tools Overview

| Tool | Description |
|------|-------------|
| **List Hosts** | Retrieve all monitored hosts with optional folder filtering, output as table/CSV/Markdown |
| **Add Host** | Create a host, run service discovery (fix_all), and activate changes — all in one step |
| **Remove Host** | Delete a host from Checkmk and activate changes |

---

## List Hosts

Retrieve all hosts from Checkmk with optional folder filtering. Results are always displayed as a table, with optional file export.

**Parameters:**

| Parameter | Type | Default | Description |
|-----------|------|---------|-------------|
| Folder Filter | Text | *(empty)* | Filter by folder path (e.g., `/servers/linux`). Leave empty to list all hosts |
| Output Format | Select | Table only | Table only, CSV file, Markdown file, or All formats |
| Data Source | Select | Use fields above | Source of folder filter: fields or job input data |
| Input Data Path | Text | *(empty)* | Dot-notation path to folder value in previous job output |

**Example Output:**

```json
{
  "tool": "Checkmk",
  "action": "listHosts",
  "hostCount": 5,
  "folder": "(all)",
  "hosts": [
    { "hostname": "webserver01", "ip": "192.168.1.10", "folder": "/servers/linux" },
    { "hostname": "dbserver01", "ip": "10.0.1.50", "folder": "/servers/databases" },
    { "hostname": "mailserver", "ip": "(DNS)", "folder": "/" }
  ],
  "timestamp": "2026-02-22T10:00:00.000Z"
}
```

**Output Files:**

| Format | Filename | Description |
|--------|----------|-------------|
| CSV | `checkmk-hosts.csv` | Comma-separated with columns: Hostname, IP Address, Folder |
| Markdown | `checkmk-hosts.md` | Formatted table with headers and caption |

**Bucket Input Example:**
```json
{
  "folder": "/servers/linux"
}
```
Input Data Path: `folder`

---

## Add Host

Create a new host in Checkmk, automatically run service discovery, and activate all changes — in a single operation.

**What happens when you add a host:**

1. **Create Host** — Registers the host in Checkmk with the specified name, IP address, and folder
2. **Service Discovery** — Runs `fix_all` service discovery to automatically detect and configure monitoring services
3. **Activate Changes** — Pushes the configuration to the monitoring core so the host is immediately monitored

**Parameters:**

| Parameter | Type | Default | Description |
|-----------|------|---------|-------------|
| Host Name | Text | *(empty)* | Hostname to add to Checkmk monitoring (required) |
| IP Address | Text | *(empty)* | IPv4 address (optional). Leave empty for DNS resolution |
| Folder | Text | *(empty)* | Destination folder path (e.g., `/servers/linux`). Leave empty for root folder `/` |
| Data Source | Select | Use fields above | Source of host name: fields or job input data |
| Input Data Path | Text | *(empty)* | Dot-notation path to host name in previous job output |

**Example Output:**

```json
{
  "tool": "Checkmk",
  "action": "addHost",
  "hostName": "webserver02",
  "ipAddress": "192.168.1.20",
  "folder": "/servers/linux",
  "activated": true,
  "timestamp": "2026-02-22T10:05:00.000Z"
}
```

**Bucket Input Example:**
```json
{
  "hostName": "new-server-01"
}
```
Input Data Path: `hostName`

> **Note:** Service discovery requires the Checkmk agent to be installed on the target host, or the host must be reachable via SNMP. If the agent is not yet installed, service discovery will be attempted but may not find services — you can re-run discovery later from the Checkmk GUI.

---

## Remove Host

Delete a host from Checkmk and activate the changes. The plugin retrieves the host's ETag for safe deletion (optimistic locking) and handles the full cleanup.

**What happens when you remove a host:**

1. **Retrieve Host** — Fetches the host configuration and its ETag for optimistic locking
2. **Delete Host** — Removes the host from Checkmk using the ETag to prevent conflicts
3. **Activate Changes** — Pushes the updated configuration so the host is immediately removed from monitoring

**Parameters:**

| Parameter | Type | Default | Description |
|-----------|------|---------|-------------|
| Host Name | Text | *(empty)* | Hostname to remove from Checkmk monitoring (required) |
| Data Source | Select | Use fields above | Source of host name: fields or job input data |
| Input Data Path | Text | *(empty)* | Dot-notation path to host name in previous job output |

**Example Output:**

```json
{
  "tool": "Checkmk",
  "action": "removeHost",
  "hostName": "webserver02",
  "activated": true,
  "timestamp": "2026-02-22T10:10:00.000Z"
}
```

**Bucket Input Example:**
```json
{
  "hostName": "old-server-01"
}
```
Input Data Path: `hostName`

---

## Input Data (From Previous Job or Bucket)

All tools support receiving input data from a previous job's output or from a user-created bucket.

### How to Use Input Data

**IMPORTANT:** You must configure BOTH settings:

1. **Data Source** → Set to "Use job input data"
2. **Input Data Path** → Set to the field name that contains your data (e.g., `hostName`, `folder`)

> ⚠️ **The Input Data Path is required!** Without it, the tool won't find your data.

### Input Data Examples

**Add host from previous job output:**

If your previous job outputs:
```json
{
  "hostname": "new-server-01",
  "ip": "10.0.1.100"
}
```

**Configuration:**
- Data Source: `Use job input data`
- Input Data Path: `hostname`

**Result:** The host name `new-server-01` will be used.

### Common Input Data Paths

| Tool | Input Data Path | Example bucket data |
|------|-----------------|---------------------|
| List Hosts | `folder` | `{"folder": "/servers/linux"}` |
| Add Host | `hostName` | `{"hostName": "new-server-01"}` |
| Remove Host | `hostName` | `{"hostName": "old-server-01"}` |

### Nested Data

For nested structures, use dot-notation:

```json
{
  "server": {
    "name": "webserver01"
  }
}
```

Input Data Path: `server.name`

### Chaining with Other Plugins

**Example: Network Scanner → Checkmk Add Host**

1. **Job 1:** Run the Network Scanner plugin to discover active hosts
2. **Job 2:** Add discovered hosts to Checkmk using input data
   - Data Source: `Use job input data`
   - Input Data Path: `activeIPs` (or a specific host from the output)

---

## Output Data Reference

All tools output structured data accessible to downstream workflow events via `data.*` paths.

| Tool | Key Output Fields |
|------|-------------------|
| List Hosts | `data.hostCount`, `data.folder`, `data.hosts[]`, `data.hosts[].hostname`, `data.hosts[].ip`, `data.hosts[].folder` |
| Add Host | `data.hostName`, `data.ipAddress`, `data.folder`, `data.activated` |
| Remove Host | `data.hostName`, `data.activated` |

All tools include `data.tool` (always `"Checkmk"`), `data.action`, and `data.timestamp`.

---

## Checkmk REST API Reference

The plugin uses the following Checkmk REST API v1.0 endpoints:

| Operation | Method | Endpoint |
|-----------|--------|----------|
| List all hosts | GET | `/domain-types/host_config/collections/all` |
| Create a host | POST | `/domain-types/host_config/collections/all` |
| Get a host (for ETag) | GET | `/objects/host_config/{host_name}` |
| Delete a host | DELETE | `/objects/host_config/{host_name}` |
| Service discovery | POST | `/objects/host/{host_name}/actions/discover_services/invoke` |
| Get pending changes | GET | `/domain-types/activation_run/collections/pending_changes` |
| Activate changes | POST | `/domain-types/activation_run/actions/activate-changes/invoke` |

**Authentication:** `Authorization: Bearer <username> <secret>`

**ETag Handling:**
- The Checkmk REST API uses HTTP ETags for optimistic locking
- Delete operations require an `If-Match` header with the host's ETag
- Service discovery requires an `If-Match` header with the host's ETag
- Activate changes requires an `If-Match` header with the pending changes ETag
- The plugin handles all ETag management automatically

---

## Troubleshooting

### Common Errors

| Error | Cause | Solution |
|-------|-------|----------|
| `CHECKMK_SERVER is required` | Missing vault secret | Add `CHECKMK_SERVER` to xyOps Secret Vault |
| `HTTP 0: No such host is known` | DNS resolution failure | Verify the server hostname is resolvable from the xysat machine. Consider using an IP address instead |
| `HTTP 401: Couldn't log in` | Invalid credentials | Verify `CHECKMK_USERNAME` and `CHECKMK_SECRET` in the vault. Ensure the user is an automation user |
| `HTTP 404: Not Found` | Wrong site name or endpoint | Verify `CHECKMK_SITE` matches the actual site name in Checkmk |
| `HTTP 409: Conflict` | Another activation running | The plugin retries once after 10 seconds. If persistent, check the Checkmk GUI for stuck activations |
| `HTTP 412: ETag didn't match` | Concurrent modification | Another user modified the object. Retry the operation |
| `HTTP 422: No pending changes` | Nothing to activate | Not an error — the changes were already activated |
| `HTTP 428: If-Match header required` | ETag not provided | This should be handled automatically. If it occurs, check the Checkmk version compatibility |
| `Connection timed out` | Network issue | Verify network connectivity between the xysat machine and the Checkmk server |

### Network Requirements

The xysat server (where the plugin runs) must be able to reach the Checkmk server:

- **Protocol:** HTTP (port 80) or HTTPS (port 443)
- **Direction:** xysat → Checkmk server (outbound)
- **DNS:** The `CHECKMK_SERVER` hostname must be resolvable from the xysat machine

### Checkmk Version Compatibility

The plugin uses the Checkmk REST API v1.0, which is available in:
- Checkmk 2.0 and later (Raw, Enterprise, Cloud, MSP editions)

---

## Dependencies

- PowerShell 7.0 or higher
- Network access to the Checkmk server REST API

---

## License

This project is licensed under the MIT License - see the [LICENSE](LICENSE) file for details.

---

## Author

**Tim Alderweireldt**
- Plugin: xyOps Checkmk
- Year: 2026

---

## Version History

### v1.0.0 (2026-02-22)
- Initial release
- **List Hosts** — Retrieve all Checkmk hosts with optional folder filtering
- **Add Host** — Create host + service discovery (fix_all) + activate changes in one step
- **Remove Host** — Delete host + activate changes
- Secret vault support for connection parameters (`CHECKMK_SERVER`, `CHECKMK_SITE`, `CHECKMK_USERNAME`, `CHECKMK_SECRET`, `CHECKMK_PROTOCOL`)
- HTTP and HTTPS protocol support
- Input data support from previous xyOps workflow steps
- CSV and Markdown file output for host listings
- Automatic ETag handling for all API operations
- Activation retry on conflict (409)

---

## Copyright

(c) 2026 Tim Alderweireldt
