# Tailscale on Asuswrt-Merlin

Run the official ARM64 Tailscale client as a kernel-mode subnet router, without Entware or a repackaged client. Merlin supplies boot and USB hooks; this script handles the USB install path and service restarts that Tailscale’s built-in automatic updater doesn’t handle on Merlin.

## Setup

- On an ARM64 Merlin router (tested: RT-AX86U in Media Bridge mode), enable LAN SSH and **JFFS custom scripts and configs** under **Administration → System**. Use a dedicated ext4 USB volume labelled `TAILSCALE`. The script checks for at least 256 MiB free before installation and before each update. Formatting erases the volume. Don’t share the `.tailscale` directory or the volume root for writing: the Tailscale executables run as root. Merlin still can (and does, with default settings) share ordinary top-level folders automatically over SMB.
- From this directory on your computer, copy the script, replacing the login and IP if needed:

  ```sh
  ssh admin@192.168.1.1 'cat > /jffs/scripts/tailscale-merlin && chmod 700 /jffs/scripts/tailscale-merlin' < tailscale-merlin
  ```

- SSH into the router. These commands download and checksum the [official static binaries](https://pkgs.tailscale.com/stable/#static) in `/tmp/mnt/TAILSCALE/.tailscale`, keep keys and trusted hashes in `/jffs/tailscale`, and register [Merlin hooks](https://github.com/Asuswrt-Merlin/asuswrt-merlin.ng/wiki/User-scripts). **For new hooks only**; if any exist, integrate the corresponding calls instead of replacing them.

  ```sh
  cd /jffs/scripts
  ./tailscale-merlin install
  for hook in services-start post-mount unmount services-stop; do
      ln -s tailscale-merlin "$hook"
  done
  ./tailscale-merlin boot
  ```

- Once the daemon starts, substitute your LAN subnet below. Open the login link printed by the first command and finish signing in before running the remaining commands. On this ASUS in Media Bridge mode the script enables system-wide IPv4 forwarding. Keep other Tailscale installations off.

  ```sh
  ./tailscale-merlin cli up --accept-dns=false --advertise-routes=192.168.1.0/24
  ./tailscale-merlin cli set --auto-update=false --webclient
  ./tailscale-merlin cli ip -4
  ./tailscale-merlin update
  ```

- The installer pins a specific release by checksum. The `update` command checks for a newer stable release straight away.
- Approve the route in [Machines](https://login.tailscale.com/admin/machines). Reboot and test access to another LAN device over mobile data.

## Tailscale Status and Management Servers

The two pages look similar because both get their data from the same Tailscale daemon (`tailscaled`) through its LocalAPI.

- **Management — `http://<Tailscale-IP>:5252/`** (use the address printed above). This server runs inside `tailscaled`. Tailscale identifies the connecting device. The page opens read-only; authorised users can sign in to change settings. Setup explicitly enables the [management server](https://tailscale.com/docs/features/client/device-web-interface) with `--webclient`, independently of the LAN server.
- **LAN status / login — `http://<router-LAN-IP>:5252/`** (optional). This server runs in the `tailscale` command-line client (`tailscale web`). Anyone who can reach it can view status over plain HTTP without signing in. Once the router is connected, **Sign in** directs the browser to the management server if it can reach it.

**Why `LAN_WEB_UI=false` by default?** The Tailscale LAN server doesn’t require the ASUS administrator login. Someone who can reach the page could use **their own Tailscale account** to register your router on **their tailnet**. In Tailscale 1.106.6, `--readonly` hides the link to management but [uses the same device login handler](https://github.com/tailscale/tailscale/blob/v1.106.6/client/web/web.go#L301-L306). It doesn’t disable registration.

If you trust everyone who can reach the LAN page, set `LAN_WEB_UI=true` in the script before starting the service. Running `tailscale web` without `--readonly` would enable the management server at startup if it wasn’t already enabled (the above setup already enables the management server by default with `--webclient`, even when the LAN server is off). Instead of using the default `localhost:8088`, the script waits up to 60 seconds for a single LAN IPv4 address and binds to that address only. The two servers can share port **5252** because they listen on different IP addresses.

## Updates

- At 04:00 router time, or manually with `/jffs/scripts/tailscale-merlin update`, check the USB mount, free space, binary hashes, lock and daemon health.
- Stage the pair separately and run `tailscale update --yes --track=stable`. Tailscale verifies the signed download. No change means no restart.
- Restart on the new pair. Keep it only if the new daemon comes online without health warnings within 30 seconds. Otherwise restart the previous pair. This rolls back binaries, not device state.
- Check **System Log** for `TailscaleUpdate`, or `/var/run/tailscale-merlin/` for temporary logs. To check status, run `/jffs/scripts/tailscale-merlin cli status`.

## Uninstall

Connect over SSH from the LAN, not through Tailscale. Stop the service and remove the scheduled update and the hook links created above. If you edited existing hooks, remove just the calls you added.

```sh
cd /jffs/scripts
./tailscale-merlin stop
cru d TailscaleUpdate
for hook in services-start post-mount unmount services-stop; do
    if [ "$(readlink "$hook")" = tailscale-merlin ]; then rm "$hook"; fi
done
```

Remove the router from [Machines](https://login.tailscale.com/admin/machines). Delete `/jffs/scripts/tailscale-merlin` and `/jffs/tailscale` (including the device keys) from the router, and `/tmp/mnt/TAILSCALE/.tailscale` from the USB volume. Reboot to restore Merlin’s normal IPv4 forwarding settings.
