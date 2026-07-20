# Nessus Essentials Plus on Proxmox — Beginner Lab Guide

Build your own vulnerability-scanning lab: run **Tenable Nessus Essentials Plus** inside a **Proxmox LXC container**, then use the included scripts to set up credentialed scans of Windows and Linux machines.

No prior experience required. If you can follow instructions and copy/paste commands, you can build this.

---

## 🎓 Nessus Essentials Plus is FREE for Education

**Verified students and instructors get a free 1-year license to Nessus Essentials Plus** (normally $199/year) through the [Tenable Nessus for Education program](https://www.tenable.com/tenable-nessus-for-education).

| | Nessus Essentials | Nessus Essentials Plus (Education) |
|---|---|---|
| Cost | Free for everyone | **Free for verified students/instructors** |
| IP limit | 16 IPs | **20 IPs** |
| Plugin updates | Standard | **Real-time** |
| Reporting | Basic | **PDF / HTML reports** |

👉 **Students/instructors:** register at <https://www.tenable.com/tenable-nessus-for-education> (eligibility verification required — each person gets their own individual license).

👉 **Everyone else:** the standard free [Nessus Essentials](https://www.tenable.com/products/nessus/nessus-essentials) works with this guide too — everything below is identical, you just have a 16-IP limit.

---

## What You'll Build

```
┌──────────────────────── Proxmox host ────────────────────────┐
│                                                              │
│  ┌─────────────────────┐      scans      ┌────────────────┐  │
│  │  LXC container      │ ───────────────▶│  Windows VM    │  │
│  │  Ubuntu 22.04       │                 └────────────────┘  │
│  │  Nessus (port 8834) │      scans      ┌────────────────┐  │
│  │                     │ ───────────────▶│  Linux VM      │  │
│  └─────────────────────┘                 └────────────────┘  │
│                                                              │
└──────────────────────────────────────────────────────────────┘
```

## Prerequisites

- A working [Proxmox VE](https://www.proxmox.com/en/proxmox-virtual-environment/overview) server (free, runs on almost any spare PC)
- At least **4 GB RAM and 40 GB disk** free for the container
- A free Tenable account + activation code (Step 1)
- Optional: a Windows and/or Linux VM on the same network to scan

> ⚠️ **Legal note:** Only scan systems **you own or have written permission to scan**. Scanning networks you don't own can be illegal. Keep everything inside your own lab.

---

## Step 1 — Get Your Free License

1. **Students/instructors:** go to <https://www.tenable.com/tenable-nessus-for-education>, click **Register now**, and complete the student/educator verification.
   **Everyone else:** register for [Nessus Essentials](https://www.tenable.com/products/nessus/nessus-essentials).
2. Tenable emails you an **activation code** — save it, you'll need it in Step 4.

## Step 2 — Create the Proxmox LXC Container

1. In the Proxmox web UI, download a template: **your node → local storage → CT Templates → Templates** → download **ubuntu-22.04-standard**.
2. Click **Create CT** (top right) and use these settings:

   | Setting | Value |
   |---|---|
   | Hostname | `nessus` |
   | Password | choose a strong root password |
   | Template | ubuntu-22.04-standard |
   | Disk | 40 GB |
   | Cores | 4 (2 minimum) |
   | Memory | 8192 MB (4096 minimum) |
   | Network | DHCP (or a static IP on your LAN) |

3. **Uncheck "Unprivileged container"** on the first screen — Nessus needs a privileged container to run all scan types properly. (You can try unprivileged first if you prefer; some scan types may fail.)
4. Finish the wizard, then select the container → **Options → Features** → enable **Nesting**.
5. Start the container and open its **Console** (log in as `root`).

## Step 3 — Install Nessus in the Container

Inside the container console:

```bash
# Update the OS
apt update && apt -y upgrade

# Download the latest Nessus .deb for Ubuntu/Debian (amd64)
curl -o Nessus-latest.deb \
  'https://www.tenable.com/downloads/api/v2/pages/nessus/files/Nessus-latest-ubuntu1404_amd64.deb'

# Install and start it
dpkg -i Nessus-latest.deb
systemctl enable --now nessusd

# Find your container's IP address
hostname -I
```

> If the download URL gives you trouble, grab the current Ubuntu amd64 `.deb` from the [Tenable Downloads page](https://www.tenable.com/downloads/nessus) and upload it to the container instead.

## Step 4 — Activate and Run Your First Scan

1. From any PC on your network, browse to: `https://<container-ip>:8834`
   (accept the self-signed-certificate warning — that's expected).
2. Choose the registration option matching your license and paste your activation code from Step 1.
3. Create your admin username and password.
4. Wait for plugins to download and compile — **this takes 30–60+ minutes**. Go get a coffee; it's normal.
5. Click **New Scan → Basic Network Scan**, enter the IP of a lab VM, and hit **Launch**. 🎉

## Step 5 — Level Up: Credentialed Scans

A basic (uncredentialed) scan only sees a machine from the outside. A **credentialed scan** logs into the target and finds far more: missing patches, weak configurations, outdated software. This is how real vulnerability management is done.

The scripts in [`scripts/`](scripts/) create a dedicated, locked-down scan account on each target so you never have to use your personal admin credentials:

### Windows targets — [`create-nessus-windows-account.ps1`](scripts/create-nessus-windows-account.ps1)

Run in an **elevated (Run as Administrator)** PowerShell on the Windows target:

```powershell
.\create-nessus-windows-account.ps1
# You'll be prompted (securely) for the new account's password
```

What it does: creates a local `svc_nessus` admin account, enables the Remote Registry service, opens SMB/WMI firewall rules, allows remote use of the local admin token (required for local-account credentialed scans), and blocks interactive/RDP logon so the account can only be used over the network.

Then in Nessus: **scan settings → Credentials → Windows** → enter `svc_nessus` and the password.

### Linux targets — [`create-nessus-linux-account.sh`](scripts/create-nessus-linux-account.sh)

> **RHEL / CentOS Stream / Rocky / AlmaLinux / Fedora?** Use [`create-nessus-rhel-account.sh`](scripts/create-nessus-rhel-account.sh) instead — same setup steps, but it also fixes the SELinux context on `~/.ssh` (the most common cause of silent key-auth failure on RHEL) and warns if firewalld isn't allowing SSH.

**First**, generate an SSH key pair for scanning (on any machine):

```bash
ssh-keygen -t ed25519 -f nessus-scan -C "nessus-scan"
```

**Edit the script** and paste the contents of `nessus-scan.pub` into the `EMBEDDED_PUBKEY` variable, and set the scanner IP default to your Nessus container's IP. Then on each Linux target:

```bash
sudo ./create-nessus-linux-account.sh
```

What it does: creates a `svc_nessus` account with **SSH-key-only login** (password disabled), restricts the key to your scanner's IP with no port/agent/X11 forwarding, and grants passwordless sudo so Nessus can run privileged checks.

Then in Nessus: **scan settings → Credentials → SSH** → auth method **public key**, username `svc_nessus`, upload the **private** key (`nessus-scan`), elevation: **sudo**.

---

## Troubleshooting

| Problem | Fix |
|---|---|
| Can't reach `https://<ip>:8834` | Check the container is running and `systemctl status nessusd`. Use `https://`, not `http://`. |
| Plugins stuck compiling | Give it more time (up to an hour) and make sure the container has ≥4 GB RAM. |
| Windows credentialed scan fails | Confirm the script ran as Administrator, target and scanner can reach each other on TCP 445, and you're using the correct password. |
| Linux credentialed scan fails | Confirm you replaced the placeholder public key, the scanner IP in the script matches the Nessus container's actual IP, and test with `ssh -i nessus-scan svc_nessus@<target>` from the container. |
| Key auth fails on RHEL-family targets | Almost always SELinux context — run the RHEL script (it runs `restorecon` for you), or manually: `restorecon -RF /home/svc_nessus/.ssh`. |
| Scan finds almost nothing | You're probably running uncredentialed — add credentials (Step 5). |

## Security Notes

- The scan account has admin/root rights — that's required for deep checks, but treat its credentials like gold.
- Both scripts restrict the account where possible (network-only logon on Windows, key-only + source-IP-restricted SSH on Linux).
- Never commit real passwords, private keys, or your internal IPs to a public repo.
- When you're done with the lab, disable or delete the `svc_nessus` accounts.

## Learn More

- [Tenable Nessus for Education — instructor/student guide](https://www.tenable.com/guides/tenable-nessus-for-education)
- [Nessus documentation](https://docs.tenable.com/nessus/)
- [Nessus Fundamentals course](https://www.tenable.com/education/courses/nessus-fundamentals)
- [Proxmox VE documentation](https://pve.proxmox.com/pve-docs/)

## License

[MIT](LICENSE) — use it, fork it, teach with it.
