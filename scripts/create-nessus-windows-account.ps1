#Requires -RunAsAdministrator
<#
.SYNOPSIS
    Provision a local Nessus credentialed-scan account and scan prerequisites.
.DESCRIPTION
    Creates a dedicated local admin account for Nessus credentialed scans,
    enables the Remote Registry service, opens SMB/WMI firewall rules, and
    (optionally) locks the account down to network-only logon.
.EXAMPLE
    .\create-nessus-windows-account.ps1                  # prompts securely for password
    .\create-nessus-windows-account.ps1 -ScannerIP 192.0.2.10 -ScopeFirewallToScanner
#>
param(
    [string]$Username = "svc_nessus",
    [securestring]$Password,
    [string]$ScannerIP = "192.0.2.10",    # CHANGE ME: your Nessus scanner's IP (used only with -ScopeFirewallToScanner)
    [switch]$ScopeFirewallToScanner = $false,  # OFF by default: only enable after confirming the scanner's real egress IP
    [switch]$DenyInteractiveLogon = $true
)

$ErrorActionPreference = 'Stop'

try {
    # Prompt for the password securely if not supplied (never on the command line)
    if (-not $Password) {
        $Password = Read-Host "Enter password for $Username" -AsSecureString
    }

    $Description = "Nessus scan service account"

    # Create or update the local user
    $User = Get-LocalUser -Name $Username -ErrorAction SilentlyContinue
    if (-not $User) {
        New-LocalUser -Name $Username `
            -Password $Password `
            -FullName "Nessus Scan Account" `
            -Description $Description `
            -PasswordNeverExpires `
            -UserMayNotChangePassword
        Write-Host "Created local user: $Username"
    } else {
        Set-LocalUser -Name $Username -Password $Password
        Write-Host "Updated password for existing user: $Username"
    }

    Enable-LocalUser -Name $Username

    # Add to local Administrators
    $AdminGroup = "Administrators"
    $AlreadyAdmin = Get-LocalGroupMember -Group $AdminGroup -ErrorAction SilentlyContinue |
        Where-Object { $_.Name -like "*\$Username" -or $_.Name -eq $Username }
    if (-not $AlreadyAdmin) {
        Add-LocalGroupMember -Group $AdminGroup -Member $Username
        Write-Host "Added $Username to Administrators"
    } else {
        Write-Host "$Username already in Administrators"
    }

    # Remote Registry (required for many Nessus Windows checks)
    Set-Service -Name RemoteRegistry -StartupType Automatic
    Start-Service -Name RemoteRegistry

    # Firewall: enable SMB + WMI, optionally scoped to the scanner only
    Enable-NetFirewallRule -DisplayGroup "File and Printer Sharing" -ErrorAction SilentlyContinue
    Enable-NetFirewallRule -DisplayGroup "Windows Management Instrumentation (WMI)" -ErrorAction SilentlyContinue

    if ($ScopeFirewallToScanner -and $ScannerIP) {
        # NOTE: restricts the built-in SMB/WMI rules host-wide to $ScannerIP.
        # Only enable this if $ScannerIP is the Nessus engine's ACTUAL egress IP --
        # if it isn't, credentialed SMB auth will fail (port 445 blocked for the scan).
        # Also skip on hosts that legitimately serve SMB/WMI to others.
        Set-NetFirewallRule -DisplayGroup "File and Printer Sharing" -RemoteAddress $ScannerIP -ErrorAction SilentlyContinue
        Set-NetFirewallRule -DisplayGroup "Windows Management Instrumentation (WMI)" -RemoteAddress $ScannerIP -ErrorAction SilentlyContinue
        Write-Host "Scan firewall rules restricted to source: $ScannerIP"
    }

    # Allow local admin token over the network for Nessus (UAC remote-token filter off).
    # Required for LOCAL-account credentialed scans; unnecessary if you scan with a domain account.
    New-ItemProperty `
        -Path "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System" `
        -Name "LocalAccountTokenFilterPolicy" `
        -Value 1 -PropertyType DWord -Force | Out-Null

    # Optional: deny interactive + RDP logon so the account is network-only
    if ($DenyInteractiveLogon) {
        $sid = (Get-LocalUser -Name $Username).SID.Value
        $tmp = "$env:TEMP\nessus_secpol.inf"
        secedit /export /cfg $tmp /areas USER_RIGHTS | Out-Null
        $cfg = Get-Content $tmp
        foreach ($right in 'SeDenyInteractiveLogonRight','SeDenyRemoteInteractiveLogonRight') {
            if ($cfg -match "^$right") {
                $cfg = $cfg -replace "^($right\s*=\s*.*)$", "`$1,*$sid"
            } else {
                $cfg += "$right = *$sid"
            }
        }
        Set-Content $tmp $cfg
        secedit /configure /db "$env:TEMP\nessus_secpol.sdb" /cfg $tmp /areas USER_RIGHTS | Out-Null
        Remove-Item $tmp, "$env:TEMP\nessus_secpol.sdb" -ErrorAction SilentlyContinue
        Write-Host "Denied interactive and RDP logon for $Username (network logon only)"
    }

    Write-Host "Nessus local scan account configured: $env:COMPUTERNAME\$Username"
}
catch {
    Write-Error "Provisioning failed on $env:COMPUTERNAME : $_"
    exit 1
}
