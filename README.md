# tailscale-merlin: Tailscale WebUI for Asuswrt-Merlin

Keep your existing TAILMON, Entware or command-line setup and add just the WebUI. Or install stock Tailscale from scratch, running it from USB or **directly from internal flash (no USB required)**.

**All installations:**

- **Native Merlin WebUI integration.** Register, unregister, pause and resume Tailscale, check connection status and health warnings, and manage subnet routing under **Advanced Settings → Tailscale**. **Supports standard and ROG themes.**
- **Automatic subnet discovery.** Choose which IPv4 and IPv6 LAN and WAN subnets and IPv4 static routes to advertise. Manage existing advertisements even after your network configuration changes.
- **Automatic IPv4 forwarding** when you advertise an IPv4 subnet through the WebUI in Kernel mode.
- **Routing safeguards.** In Kernel mode, the WebUI warns about routes that could block local access to your router and identifies active routing conflicts.
- **Wireless Router, Access Point and Media Bridge support.** Reach your LAN even when this router isn’t your internet gateway.

**Standalone installation:**

- **Stock Tailscale.** Downloads, verifies and installs official, unmodified ARMv7 or ARM64 binaries directly from Tailscale. Runs in Kernel mode.
- **Internal flash or USB.** On flash, [mksquashfs-minimal](https://github.com/mikebeaton/mksquashfs-minimal) compresses Tailscale into SquashFS images so it can run even when the uncompressed programs wouldn’t fit.
- **Automatic signed updates and rollback.** Daily checks for signed updates from Tailscale’s stable channel. Automatically restore the previous version if an update fails its health check.
- **Internal key storage and startup integrity checks.** Device keys, configuration and trusted executable checksums stay on the router’s internal flash. Executables are verified before startup.

<a href="docs/tailscale-merlin.png"><img src="docs/tailscale-merlin.png" width="49%" alt="Tailscale status and subnet routing under Advanced Settings in Asuswrt-Merlin"></a> <a href="docs/tailscale-merlin-rog.png"><img src="docs/tailscale-merlin-rog.png" width="49%" alt="Tailscale status and subnet routing in the Asuswrt-Merlin ROG theme"></a>

## Install

If you already have Tailscale, start it before running the installer. If you plan to install Tailscale on USB, [prepare the drive](#choosing-between-internal-flash-and-usb) first.

1. In Merlin, go to **Administration → System**. Enable **SSH** (LAN only) and **JFFS custom scripts and configs**. SSH public-key authentication is recommended but not required.
2. SSH into the router and run the [latest stable installer](https://github.com/mikebeaton/tailscale-merlin/releases/latest):

   ```sh
   curl -fsSL https://github.com/mikebeaton/tailscale-merlin/releases/latest/download/install.sh | /bin/sh
   ```

3. The same installer handles all three cases:
   - **Existing Tailscale:** Type `y` to install just the WebUI. You keep your registration and settings. Your existing installation still handles startup, storage and updates.
   - **New standalone installation:** Choose **Internal flash** or **USB drive**. For USB, select a volume. You can [change storage](#change-storage) later without re-registering.
   - **Already using tailscale-merlin:** The installer updates the WebUI and keeps your installation type and storage choice.
4. Refresh Merlin and open **Advanced Settings → Tailscale**. If your router isn’t registered, [sign in to Tailscale](#register-your-device-with-tailscale).

### Using the WebUI with an existing Tailscale installation

The WebUI checks Tailscale when you open the page, then every minute while it’s visible and when you return to the tab. If you change settings elsewhere, click the WebUI’s refresh arrow to see them straight away.

**TAILMON:** **Apply** will also save the WebUI’s subnet and **Accept routes** settings in TAILMON. If they differ from TAILMON’s saved settings, you can click **Apply** without changing any checkboxes. Close TAILMON’s Configuration menu first, as an open menu may not reflect your changes and could overwrite them. In Custom mode, edit routes in TAILMON instead.

### Choosing between internal flash and USB

- **Internal flash** shares `/jffs` with Merlin and other add-ons. Allow about **45 MiB free** for the 64-bit build or **42 MiB** for 32-bit, including room for updates. The installer estimates free space after installation and during updates. On an RT-AX86U with 45 MiB free of 47 MiB, expect about **12 MiB free after installation** and **7–8 MiB during updates** with the 64-bit build.
- **USB** leaves more free space on the internal flash, but requires a **permanently connected** USB drive. Before running the installer, connect a trusted **ext4** volume with at least **256 MiB free**. The installer creates `.tailscale` without formatting the drive. Don’t share that directory or the volume root for writing: the programs run as root. By default, Merlin automatically shares ordinary top-level folders over SMB.

If the installer offers both builds for internal flash, **64-bit** is recommended when it fits. **32-bit** uses less space, especially during updates. Updates, reinstalls and [storage changes](#change-storage) keep this choice. To switch builds, [uninstall](#uninstall) and install again. You’ll need to re-register.

## Change storage

With a standalone installation, you can move between USB and internal flash without re-registering. Tailscale must be online, paused or awaiting registration. If it can’t connect, pause it before migrating.

In **Advanced Settings → Tailscale**, click **Change to USB storage** or **Change to flash storage** to see the command. When running from flash, the link appears only if a suitable USB volume is available. Click the refresh arrow after connecting a drive to check immediately. SSH into the router from the LAN, **not through Tailscale**, and run:

```sh
/jffs/scripts/tailscale-merlin migrate
```

The command copies the installed programs without downloading Tailscale again. The router can read SquashFS images but has no built-in tool to create them. Moving to flash therefore needs internet access to download and verify the [mksquashfs-minimal](https://github.com/mikebeaton/mksquashfs-minimal) compression tool. Moving to USB needs neither internet access nor large temporary files on flash, so you can still move if a Tailscale update no longer fits.

Tailscale restarts briefly. If it was online, it must come back online without new health warnings. If it was paused or awaiting registration, it must return to that state. Otherwise the router rolls back the move. Your device identity, settings and update history stay the same. If moving to flash, wait for confirmation before disconnecting the drive.

## Register your device with Tailscale

Refresh Merlin and open **Advanced Settings → Tailscale**. You can bookmark `/user/Tailscale_Merlin.asp` on your router. Click **Register** and sign in to Tailscale in the new tab. If the tab doesn’t open or you close it, click **Continue registration**. The WebUI keeps the link available for ten minutes, even if you refresh the page. After that, click **Register** again. Use a trusted connection to Merlin: the link authorises this router.

The router now has its own Tailscale address. A new standalone installation doesn’t advertise or accept any subnets by default.

To disconnect temporarily, click **Pause**. If you use TAILMON, turn off **Keep Alive** there first. You’ll need another way to reach Merlin, such as your LAN, to click **Resume**. The router keeps its registration and settings, including its advertised routes. The standalone updater skips checks while paused.

**Warning:** Other tailnet devices may still send packets for approved subnets to the paused router even though it can’t deliver them.

To sign out without uninstalling, click **Unregister** in the Connection row and confirm. This expires the router’s key and removes its local Tailscale profile, including its advertised routes.

Removing the router in **Tailscale Admin** leaves its local profile intact. TAILMON keeps its own saved advertisements even if you unregister through the WebUI.

If local tailscale or TAILMON has saved advertisements, **Register** asks what to advertise on the tailnet you join. Choose a saved list or **Clear all advertisements**. The WebUI preselects the detected LAN only if it’s the sole advertisement and the lists don’t differ. Routes may already be approved or be approved automatically.

**Register** applies your choice of subnets and exit-node advertisement **before sign-in**. Cancelling sign-in won’t undo it.

**With TAILMON**, close its Configuration menu first. If the saved lists differ, you can choose which one to use. The WebUI saves your choice in both local tailscale and TAILMON. In Custom mode, manage advertisements in TAILMON instead.

## Optional subnet routing

In **Advanced Settings → Tailscale**, tick **Advertise LAN** to share your local network, then click **Apply**. In **Tailscale Admin**, find the router and approve the route under **Edit route settings** unless your tailnet approves it automatically. **Never advertise the same LAN range on two devices in the same tailnet**, unless they are failover partners reaching the same set of devices.

**Subnet routing** also lists connected WAN subnets and active IPv4 static routes configured in Merlin. Only advertise networks you intend to share. For example, if the ASUS sits behind another home router, its WAN subnet can include devices on that router’s LAN.

Untick a subnet and click **Apply** to withdraw it. If a previously advertised network is no longer detected, it stays ticked and marked **Not detected** until you withdraw it. This also lets you remove advertisements added through the CLI. These checkboxes don’t change exit-node settings.

**Kernel mode:** Ticking an IPv4 subnet under **Subnet routing** and clicking **Apply** enables IPv4 forwarding on the router if needed. Ticking **Accept routes** under **Remote subnets** does not require or enable forwarding. Merlin already manages IPv6 forwarding as needed.

In **Access Point** and **Media Bridge** modes, the WebUI offers to turn off IPv4 forwarding when you withdraw the last IPv4 subnet or unregister from Tailscale. It only asks if tailscale-merlin enabled forwarding and Tailscale no longer needs it. Choose **Keep enabled** if another service needs it. In **Wireless Router** mode, IPv4 forwarding is needed for normal routing, so the WebUI never disables it.

**Userspace mode:** You can successfully advertise subnets without enabling IP forwarding. Ticking **Accept routes** saves your preference, but Tailscale can’t add remote routes to the router’s routing table in this mode.

In Kernel mode, tick **Accept routes advertised by other nodes** and click **Apply** to use subnets shared by other Tailscale devices. (This setting is called "Enable Site-to-Site functionality" in TAILMON.) If two routers advertise the same LAN for [failover](https://tailscale.com/docs/how-to/set-up-high-availability), leave route acceptance off on both so neither sends local traffic through the other.

**Avoid losing local access in Kernel mode.** The WebUI warns before you withdraw a directly connected subnet with **Accept routes** still ticked. Another device may advertise the same subnet without appearing in the router’s list of approved routes. Even if that device is offline, the router may send replies through it instead of your LAN. When you turn on **Accept routes**, it warns only if another device is already the primary router for a directly connected subnet. You can cancel or **Apply anyway**. If you lose local access, open Merlin via the router’s Tailscale IP. **Remote subnets** also warns when Tailscale has a route matching a directly connected subnet. Untick **Accept routes** and click **Apply**, or remove approval for the other device’s route in **Tailscale Admin**.

## Status

The WebUI shows when it last checked Tailscale. Click the refresh arrow for an immediate check. **Health warnings** shows **None** if there are no warnings or `—` if status is unavailable. Hover over a warning count or click it to read the messages.

- **WebUI only:** **Tailscale Version** shows the installation and active networking mode. If TAILMON has a different mode saved, the page shows which mode **Restart (R)** in TAILMON will switch to.
- **Standalone:** **Tailscale Version** shows when Tailscale was last checked and updated. **Installation** shows the storage location and available space, and warns if space is low for updates.

An amber warning beside the routes means forwarding is disabled for that protocol. If you’re advertising an IPv4 subnet in Kernel mode, click **Enable** to turn on IPv4 forwarding.

If you enable IPv6 in Merlin while Tailscale is running, its IPv6 address may show **Assigned but not active**. Restart Tailscale to apply the change. On a standalone installation, you can click **Restart Tailscale** beside the address. This briefly interrupts Tailscale connections.

## Updates

Rerun the installer to update tailscale-merlin. In WebUI-only mode, use your existing method to update Tailscale. The checks and rollback below apply only to standalone installations.

At 04:00 router time the service checks for stable Tailscale updates. It uses Tailscale’s signed updater. Existing health warnings don’t block updates. If the new daemon doesn’t come online without new warnings within 30 seconds, the service restores the previous binaries. Check **System Log** for `TailscaleUpdate`.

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

Type `y` to confirm or `n` to cancel. Enter alone repeats the question.

**WebUI only:** This removes the WebUI integration and leaves Tailscale, its registration and its current settings in place.

**Standalone:** This stops Tailscale, deletes its local keys, settings and installed programs, and removes the integration’s scripts, scheduled jobs and hook entries. It keeps received Taildrop files and leaves other add-ons in place.

If asked whether to disable IPv4 forwarding, press **Enter** to turn it off or type `n` to keep it on. When you remove just the WebUI, forwarding stays on if Tailscale still needs it or the uninstaller can’t check.

If you uninstalled Tailscale itself, remove the router from [Machines](https://login.tailscale.com/admin/machines) if it’s still listed. Refresh Merlin to update the menu. No reboot is normally needed.

## Test builds

Download the `installer` artifact from a successful [Actions run](https://github.com/mikebeaton/tailscale-merlin/actions/workflows/installer.yml), unzip it and copy `install.sh` to `/tmp` on the router. Run `/bin/sh /tmp/install.sh` over SSH. To build locally, run `./bundle.sh > install.sh`.

## Releases

A version tag such as `v1.0.0` pushed to GitHub publishes the tested installer and checksum; tags such as `v1.0.0-rc1` create prereleases.

For minor releases and their candidates, summarise the main changes since the previous stable release in one sentence above GitHub’s generated changelog.
