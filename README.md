# Tailscale on Asuswrt-Merlin

Connect your router to Tailscale and, optionally, reach other devices on your home LAN without installing Tailscale on each one. This uses the official ARM64 binaries in kernel mode, without Entware. Merlin handles startup; the installer adds an **Advanced Settings → Tailscale** page for registration and status. Tested on the RT-AX86U in Media Bridge mode.

## Install

1. Under **Administration → System**, enable LAN SSH and **JFFS custom scripts and configs**. Connect an ext4 USB volume labelled `TAILSCALE` with at least 256 MiB free. Keep it connected. Don’t share the volume root or `.tailscale` for writing: the programs run as root. Merlin can share ordinary top-level folders automatically over SMB.
2. Download `install.sh` from [Releases](https://github.com/mikebeaton/tailscale-merlin/releases) to `/tmp` on the router. For the latest stable release, run these commands over SSH:

   ```sh
   curl -fL https://github.com/mikebeaton/tailscale-merlin/releases/latest/download/install.sh -o /tmp/install.sh &&
   sh /tmp/install.sh
   ```

3. Leave SSH open. Refresh Merlin, go to **Advanced Settings → Tailscale** and click **Register this device**. Sign in to Tailscale within ten minutes. If the installer times out, rerun it. Use a trusted connection to Merlin: the registration link authorises this router.

The router now has its own Tailscale address. Registration doesn’t advertise any subnets.

## Optional LAN access

In **Advanced Settings → Tailscale**, tick **Advertise LAN** beside the subnet you want to share and click **Apply**. In **Tailscale Admin**, find the router and approve the route under **Edit route settings** unless your tailnet approves it automatically. Test from your phone using mobile data and Tailscale.

Untick the box and click **Apply** to withdraw that subnet. This preserves other advertised routes. The checkbox is available when Merlin can identify a single directly connected IPv4 LAN subnet. In Media Bridge mode, advertising the LAN also enables system-wide IPv4 forwarding.

## Status and management

The Merlin page shows the latest status snapshot, updated once a minute. An amber warning beside the routes means forwarding is disabled for that protocol. **Device Management** opens Tailscale’s own management page over your tailnet. There’s no separate LAN login server.

## Updates

At 04:00 router time the service checks for stable Tailscale updates. It uses Tailscale’s signed updater and restarts on the new binaries, reverting to the previous pair if the health check fails. Check **System Log** for `TailscaleUpdate`. To update the Merlin scripts and page, rerun the latest installer.

## Uninstall

Connect over SSH from the LAN, not through Tailscale. Stop the service and remove its schedules and hook links:

```sh
cd /jffs/scripts
./tailscale-merlin stop
cru d TailscaleUpdate
cru d TailscaleStatus
for hook in services-start post-mount unmount services-stop service-event-end; do
    if [ "$(readlink "$hook")" = tailscale-merlin ]; then rm "$hook"; fi
done
```

Remove the router from [Machines](https://login.tailscale.com/admin/machines). Delete `/jffs/scripts/tailscale-merlin`, `/jffs/addons/tailscale-merlin`, `/jffs/tailscale` (including the device keys) and `/tmp/mnt/TAILSCALE/.tailscale`. Reboot to clear the menu and restore Merlin’s normal forwarding settings.

## Test builds

Download the `installer` artifact from a successful [Actions run](https://github.com/mikebeaton/tailscale-merlin/actions/workflows/installer.yml), unzip it and copy `install.sh` to `/tmp` on the router. Run `sh /tmp/install.sh` over SSH. To build locally, run `./bundle.sh > install.sh`. Pushing a version tag such as `v1.0.0` publishes the tested installer and checksum; tags such as `v1.0.0-rc1` create prereleases.
