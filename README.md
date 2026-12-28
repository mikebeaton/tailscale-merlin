# Stock Tailscale on Asuswrt-Merlin

Connect your router to Tailscale and, optionally, reach other devices on your home LAN without installing Tailscale on each one. This uses the official ARM64 binaries in kernel mode, without Entware. Merlin handles startup; the installer adds an **Advanced Settings → Tailscale** page for registration and status. Tested on the RT-AX86U in Media Bridge mode.

## Install

**The USB drive must stay connected permanently.** The official Tailscale programs take about 70 MiB, more than the RT-AX86U’s entire writable internal partition (47 MiB). They run directly from the drive, not just during installation.

1. Connect a trusted **ext4** USB volume with at least **256 MiB free**. Any volume name is fine. The installer creates a `.tailscale` directory and doesn’t format the drive. Don’t share the volume root or `.tailscale` for writing: the programs run as root. Merlin can automatically share ordinary top-level folders over SMB.
2. In Merlin, go to **Administration → System**. Enable **SSH** (LAN only) and **JFFS custom scripts and configs**. SSH public-key authentication is recommended but not required.
3. SSH into the router and run the [latest stable installer](https://github.com/mikebeaton/tailscale-merlin/releases/latest):

   ```sh
   curl -fsSL https://github.com/mikebeaton/tailscale-merlin/releases/latest/download/install.sh | sh
   ```

4. Enter the number of the volume to use. The installer remembers your choice for future updates. Once installation finishes, you can close SSH.

The installer adds one marked line to each shared Merlin hook, preserving other add-ons’ commands. Upgrading replaces the hook links from earlier versions with ordinary shell scripts. The installer stops if it finds a link to another program or a hook it can’t safely edit.

## Register the router

Refresh Merlin and open **Advanced Settings → Tailscale**. You can bookmark `/user/Tailscale_Merlin.asp` on your router. Click **Register** and sign in to Tailscale in the new tab. If the tab doesn’t open or you close it, click **Continue registration**. Merlin keeps the link available for ten minutes, even if you refresh the page. After that, click **Register** again. Use a trusted connection to Merlin: the link authorises this router.

The router now has its own Tailscale address. First registration doesn’t advertise any subnets.

To sign out without uninstalling, click **Unregister** in the Connection row and confirm. This expires the router’s key and removes its local Tailscale profile, including its advertised routes.

If you remove the router in **Tailscale Admin** instead, **Register** asks whether to keep any saved route advertisements. **Keep advertising LAN** is ticked by default only when the sole saved route matches the detected LAN. For any other combination, **Keep advertised routes** is unticked.

Kept routes will be advertised to **whichever tailnet you join**. They may already be approved or be approved automatically. If you leave the box unticked, the router clears all advertisements before sign-in, even if you subsequently cancel sign-in.

## Optional LAN access

In **Advanced Settings → Tailscale**, tick **Advertise LAN** beside the subnet you want to share and click **Apply**. In **Tailscale Admin**, find the router and approve the route under **Edit route settings** unless your tailnet approves it automatically. Test from your phone using mobile data and Tailscale.

Untick the box and click **Apply** to withdraw that subnet. This preserves other advertised routes. The checkbox is available when Merlin can identify a single directly connected IPv4 LAN subnet. In Media Bridge mode, advertising the LAN also enables system-wide IPv4 forwarding.

## Status

The Merlin page shows the latest status snapshot, updated once a minute. The **Health warnings** row appears only when Tailscale reports a problem. Hover over the count or click it to read the messages. An amber warning beside the routes means forwarding is disabled for that protocol. Use **Tailscale Admin** to manage devices and approve routes. The installer doesn’t enable a separate Tailscale web server.

## Updates

At 04:00 router time the service checks for stable Tailscale updates. It uses Tailscale’s signed updater. Existing health warnings don’t block updates. If the new daemon doesn’t come online without new warnings within 30 seconds, the service restores the previous binaries. Check **System Log** for `TailscaleUpdate`. To update the Merlin scripts and page, rerun the latest installer.

## Uninstall

Leave the selected USB drive connected. SSH into the router from the LAN, **not through Tailscale**, and run:

```sh
/jffs/scripts/tailscale-merlin uninstall
```

Type `uninstall` to confirm. This stops Tailscale, deletes its local keys, settings and USB binaries, and removes the integration’s scripts, scheduled jobs and hook entries. It leaves other add-ons in place.

Remove the router from [Machines](https://login.tailscale.com/admin/machines) if it’s still listed. Reboot to clear the menu entry and restore Merlin’s normal forwarding settings.

## Test builds

Download the `installer` artifact from a successful [Actions run](https://github.com/mikebeaton/tailscale-merlin/actions/workflows/installer.yml), unzip it and copy `install.sh` to `/tmp` on the router. Run `sh /tmp/install.sh` over SSH. To build locally, run `./bundle.sh > install.sh`. Pushing a version tag such as `v1.0.0` publishes the tested installer and checksum; tags such as `v1.0.0-rc1` create prereleases.
