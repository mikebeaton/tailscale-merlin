# Stock Tailscale on Asuswrt-Merlin

- **Stock Tailscale.** Official, unmodified ARMv7 and ARM64 binaries downloaded directly from Tailscale. Runs in kernel mode.
- **Internal flash or USB.** Install Tailscale on USB, or install on internal flash even if it has less space than the uncompressed Tailscale requires (uses SquashFS and [mksquashfs-minimal](https://github.com/mikebeaton/mksquashfs-minimal)).
- **Native Merlin WebUI integration.** Register, unregister, pause and resume Tailscale, check connection status and health warnings, and manage subnet routing under **Advanced Settings → Tailscale**.
- **Automatic subnet discovery.** Select individual IPv4 and IPv6 LAN and WAN subnets and configured IPv4 static routes to advertise. Accept routes from other Tailscale devices. Manage existing advertisements even after your network configuration changes.
- **Routing safeguards.** Automatically manage IPv4 forwarding, warn before changes that could prevent local access to your router, and identify active routing conflicts.
- **Wireless Router, Access Point and Media Bridge support.** Reach your LAN even when this router isn’t your internet gateway. Tested in all three modes on the RT-AX86U.
- **Automatic signed updates and rollback.** Daily checks for signed updates from Tailscale’s stable channel. Automatically restore the previous version if an update fails its health check.
- **Internal key storage and startup integrity checks.** Device keys, configuration and trusted executable checksums stay on the router’s internal flash. Executables are verified before startup.

<p align="center">
  <a href="docs/tailscale-merlin.png"><img src="docs/tailscale-merlin.png" width="640" alt="Tailscale status and subnet routing under Advanced Settings in Asuswrt-Merlin"></a>
</p>

<p align="center">
  <a href="docs/tailscale-merlin-rog.png"><img src="docs/tailscale-merlin-rog.png" width="640" alt="Tailscale status and subnet routing in the Asuswrt-Merlin ROG theme"></a>
</p>

## Install

1. In Merlin, go to **Administration → System**. Enable **SSH** (LAN only) and **JFFS custom scripts and configs**. SSH public-key authentication is recommended but not required.
2. SSH into the router and run the [latest stable installer](https://github.com/mikebeaton/tailscale-merlin/releases/latest):

   ```sh
   curl -fsSL https://github.com/mikebeaton/tailscale-merlin/releases/latest/download/install.sh | /bin/sh
   ```

3. Choose **USB drive** and select a volume, or choose **Internal flash**. Once installation finishes, you can close SSH. Rerunning the installer keeps your existing storage choice. To move an existing installation, see [Change storage](#change-storage).

**Choosing where to run Tailscale**:

- **Internal flash** does not require a permanently connected USB device, but does share `/jffs` with Merlin and other add-ons. For example, on an RT-AX86U with 45 MiB free of 47 MiB, expect about **12 MiB free after installation** and **7–8 MiB during updates**.
- **USB** leaves more free space on the internal flash, but requires a **permanently connected** USB drive. Before running the installer, connect a trusted **ext4** volume with at least **256 MiB free**. The installer creates `.tailscale` without formatting the drive. Don’t share that directory or the volume root for writing: the programs run as root. By default, Merlin automatically shares ordinary top-level folders over SMB.

If the installer offers both builds for internal flash, **64-bit** is recommended when it fits. **32-bit** uses less space, especially during updates. Updates, reinstalls and storage changes keep your choice. To switch builds, [uninstall](#uninstall) and install again. You’ll need to re-register.

## Change storage

You can move between USB and internal flash without re-registering. Tailscale must be online, paused or awaiting registration. If it can’t connect, pause it before migrating.

In **Advanced Settings → Tailscale**, click **Change to USB storage** or **Change to flash storage** to see the command. When running from flash, the link appears only if a suitable USB volume is available. Click the refresh arrow after connecting a drive to check immediately. SSH into the router from the LAN, **not through Tailscale**, and run:

```sh
/jffs/scripts/tailscale-merlin migrate
```

The command copies the installed programs without downloading Tailscale again. Moving to flash needs internet access to download and verify the compression tool. Moving to USB needs neither internet access nor large temporary files on flash, so you can still move if a Tailscale update no longer fits.

Tailscale restarts briefly. If it was online, it must come back online without new health warnings. If it was paused or awaiting registration, it must return to that state. Otherwise the router rolls back the move. Your device identity, settings and update history stay the same. If moving to flash, wait for confirmation before disconnecting the drive.

## Register the router

Refresh Merlin and open **Advanced Settings → Tailscale**. You can bookmark `/user/Tailscale_Merlin.asp` on your router. Click **Register** and sign in to Tailscale in the new tab. If the tab doesn’t open or you close it, click **Continue registration**. Merlin keeps the link available for ten minutes, even if you refresh the page. After that, click **Register** again. Use a trusted connection to Merlin: the link authorises this router.

The router now has its own Tailscale address. First registration doesn’t advertise any subnets.

To disconnect temporarily, click **Pause**. You’ll need another way to reach Merlin to click **Resume**. The router keeps its registration and settings, including its advertised routes. It skips scheduled update checks while paused. Other devices can still route traffic through a paused router’s approved subnet routes, even though it can’t deliver it.

To sign out without uninstalling, click **Unregister** in the Connection row and confirm. This expires the router’s key and removes its local Tailscale profile, including its advertised routes.

If you remove the router in **Tailscale Admin** instead, **Register** asks whether to keep any saved route advertisements. **Keep advertising LAN** is ticked by default only when the sole saved route matches the detected LAN. For any other combination, **Keep advertised routes** is unticked.

Kept routes will be advertised to **whichever tailnet you join**. They may already be approved or be approved automatically. If you leave the box unticked, the router clears all advertisements before sign-in, even if you subsequently cancel sign-in.

## Optional subnet routing

In **Advanced Settings → Tailscale**, tick **Advertise LAN** to share your local network, then click **Apply**. In **Tailscale Admin**, find the router and approve the route under **Edit route settings** unless your tailnet approves it automatically. Test from your phone using mobile data and Tailscale.

**Subnet routing** also lists connected WAN subnets and active IPv4 static routes configured in Merlin. Only advertise networks you intend to share. For example, if the ASUS sits behind another home router, its WAN subnet can include devices on that router’s LAN.

Untick a subnet and click **Apply** to withdraw it. If a previously advertised network is no longer detected, it stays ticked and marked **Not detected** until you withdraw it. This also lets you remove advertisements added through the CLI. These checkboxes don’t change exit-node settings.

Ticking an IPv4 subnet and clicking **Apply** enables system-wide IPv4 forwarding if needed. At startup, tailscale-merlin restores it if you requested it here and an IPv4 subnet is still advertised. Accepting routes alone doesn’t enable forwarding.

In Access Point and Media Bridge modes, withdrawing the last IPv4 route or unregistering turns forwarding off only if tailscale-merlin enabled it during this boot. In Wireless Router mode, it never turns forwarding off. IPv6 forwarding is left to the router.

To use subnets shared by other Tailscale devices, tick **Accept routes advertised by other nodes** and click **Apply**. If two routers advertise the same LAN for [failover](https://tailscale.com/docs/how-to/set-up-high-availability), leave route acceptance off on both so neither sends local traffic through the other.

**Avoid losing local access.** Merlin warns before you withdraw a directly connected subnet with **Accept routes** still ticked. Another device may advertise the same subnet without appearing in the router’s list of approved routes. Even if that device is offline, the router may send replies through it instead of your LAN. When you turn on **Accept routes**, it warns only if another device is already the primary router for a directly connected subnet. You can cancel or **Apply anyway**. If you lose local access, open Merlin via the router’s Tailscale IP. **Remote subnets** warns when Tailscale has a route matching a directly connected subnet. Untick **Accept routes** and click **Apply**, or remove approval for the other device’s route in **Tailscale Admin**.

## Status

The Merlin page shows the latest status snapshot, updated once a minute. **Installation** shows where Tailscale is running, how much space is free and whether space is running low for updates. The **Health warnings** row shows **None** if the check finds no warnings or `-` if the status is unavailable. Hover over an active warning count or click it to read the messages. An amber warning beside the routes means forwarding is disabled for that protocol. If IPv4 forwarding is off while you’re advertising an IPv4 subnet, click **Enable** to turn it on system-wide for this boot. Use **Tailscale Admin** to manage devices and approve routes. The installer doesn’t enable a separate Tailscale web server.

If you enable IPv6 in Merlin while Tailscale is running, its IPv6 address may show **Assigned but not active**. Click **Restart Tailscale** beside the address to apply the change. This briefly interrupts Tailscale connections.

## Updates

At 04:00 router time the service checks for stable Tailscale updates. It uses Tailscale’s signed updater. Existing health warnings don’t block updates. If the new daemon doesn’t come online without new warnings within 30 seconds, the service restores the previous binaries. Check **System Log** for `TailscaleUpdate`. To update the Merlin scripts and page, rerun the latest installer.

**Internal flash updates.** The updater keeps the old daemon on flash until the new one passes its health check. It budgets at least 6 MiB of free flash for other uses. If space is insufficient, free space on `/jffs` or [move to USB](#change-storage), then retry.

If power fails during an update, the router can start the last committed daemon without internet access. If the command-line tool is missing, it tries to download the matching version and verifies it against the saved checksum. Some controls, including registration and route changes, need that tool. To retry recovery or an update, SSH into the router and run `/jffs/scripts/tailscale-merlin update`.

### How the router verifies Tailscale

**Downloads.** The installer includes Tailscale’s published SHA-256 checksums for the official 1.106.6 [ARMv7](https://pkgs.tailscale.com/stable/tailscale_1.106.6_arm.tgz.sha256) and [ARM64](https://pkgs.tailscale.com/stable/tailscale_1.106.6_arm64.tgz.sha256) archives. It checks the download against the matching checksum before extracting either program. Subsequent updates use Tailscale’s own signature verification system (`distsign`).

**Startup.** The router checks the executables against SHA-256 checksums saved in `/jffs/tailscale/current`. After an update, it replaces the checksums only if the new daemon passes its health check.

- **USB:** the router identifies the volume by its UUID and verifies both programs before startup. Keeping the checksums off the removable drive protects against changes to the drive alone, not against someone with administrator access to the router.
- **Internal flash:** the installer automatically downloads and verifies [mksquashfs-minimal](https://github.com/mikebeaton/mksquashfs-minimal). It keeps the tool on flash and checks it before use. This compresses the unmodified programs into separate read-only filesystems. The router checks each image before mounting it and compares the program inside with the original. The kernel decompresses data as needed. USB installations don’t use this tool.

## Uninstall

If you installed on USB, leave that drive connected.

SSH into the router from the LAN, **not through Tailscale**, and run:

```sh
/jffs/scripts/tailscale-merlin uninstall
```

Type `y` to confirm or `n` to cancel. Enter alone repeats the question. This stops Tailscale, deletes its local keys, settings and installed programs, and removes the integration’s scripts, scheduled jobs and hook entries. It keeps received Taildrop files and leaves other add-ons in place.

In Access Point and Media Bridge modes, if tailscale-merlin enabled IPv4 forwarding during this boot, the uninstaller asks whether to turn it off. Press **Enter** to turn it off (recommended), or type `n` to leave it on if another service needs it. Either choice continues the uninstall.

Remove the router from [Machines](https://login.tailscale.com/admin/machines) if it’s still listed. Refresh Merlin to update the menu. No reboot is normally needed.

## Test builds

Download the `installer` artifact from a successful [Actions run](https://github.com/mikebeaton/tailscale-merlin/actions/workflows/installer.yml), unzip it and copy `install.sh` to `/tmp` on the router. Run `/bin/sh /tmp/install.sh` over SSH. To build locally, run `./bundle.sh > install.sh`.

## Releases

A version tag such as `v1.0.0` pushed to GitHub publishes the tested installer and checksum; tags such as `v1.0.0-rc1` create prereleases.

For minor releases, put a one-sentence summary of the main changes above the generated changelog on GitHub.
