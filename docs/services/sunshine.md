# Sunshine

Sunshine streams a screen on gmktec to a Moonlight client over the LAN. gmktec is headless, so `gmktec/sunshine.nix` also runs a headless sway session for Sunshine to capture, and a USB capture card puts a physical Nintendo Switch into that session. How the keyboard drives the Switch, and which program holds which device: [Nintendo Switch](switch.md).

Sunshine is the **host**, Moonlight is the **client**. There is no web player — the client is a native app on the machine you want to watch from. `moonlight-embedded` is installed on gmktec only so `moonlight list 127.0.0.1` can verify the host from an SSH shell.

| Item | Value |
|------|-------|
| Web UI | `https://192.168.0.51:47990`, HTTPS only, self-signed, HTTP basic auth |
| Ports | 47984, 47989, 47990, 48010 TCP; 47998-48000, 48002, 48010 UDP. LAN only |
| Module | `hosts/nixos/gmktec/sunshine.nix` |
| Capture card | UltraSemi "USB3 Video", UVC + USB Audio, `/dev/video0`, on a 5 Gbps port |
| Session | `sway-headless.service`, one virtual output at 1920x1080 |
| Encoder | `h264_vaapi` / `hevc_vaapi` on `/dev/dri/renderD128` |
| State | `~eric/.config/sunshine/`. Not backed up — re-pairing takes under a minute |

No portless alias: Portless terminates TLS and proxies plain HTTP to the backend, and 47990 speaks TLS only, so an alias would serve a protocol error. No Pangolin route either — streaming is latency-bound UDP and the tunnel adds a round trip to a VPS in another city.

## Watch the Switch from a laptop

Time: about 5 minutes, most of it installing the client.

1. On the client, install Moonlight — `brew install --cask moonlight`, or a build from [moonlight-stream.org](https://moonlight-stream.org).
2. Open `https://192.168.0.51:47990`, accept the self-signed certificate, and log in as `eric`.
3. Open Moonlight. gmktec appears over mDNS; if it does not, add `192.168.0.51` by hand.
4. Click the gmktec tile for a PIN, then type that PIN into the web UI's **PIN** tab. It expires in about a minute.
5. Pick **Switch** for the capture card, **Desktop** for the bare sway session, or **Automation** for [Pokémon Automation](pokemon-automation.md). **Switch** and **Automation** share the capture card, so only one of them can run: see [who holds what](switch.md#who-holds-what).

All three apps are declared in `services.sunshine.applications` (**Automation** in `gmktec/pokemon-automation.nix`), which turns off app editing in the web UI. Add an app by editing the module, not the browser.

The generated config points `file_apps` at a store path, so `~/.config/sunshine/apps.json` is not read. If one appears there, Sunshine wrote it before the apps were declarative and it is dead — delete it rather than editing it.

## Capture card

The card presents two UVC video interfaces, two USB Audio interfaces and a HID interface. `/dev/video0` is the capture node; `/dev/video1` belongs to the same device and enumerates no formats.

`v4l2-ctl -d /dev/video0 --list-formats-ext` reports `YUYV` and `MJPG`, both up to 1920x1080@60. The module takes **YUYV**, uncompressed: raw 1080p60 4:2:2 needs about 2 Gbps and the port gives 5, so taking it raw drops a JPEG encode on the card and a decode on gmktec. Move the card to a 480 Mbps port and `input_format` has to become `mjpeg`.

`video_size` and `framerate` are both set explicitly. With neither, ffmpeg's v4l2 demuxer takes the driver default of 640x480.

The card has no `VIDIOC_QUERY_DV_TIMINGS`, so there is no way to ask it whether an HDMI signal is present. Looking at the stream is the only test.

### Check the capture without a client

```bash
mpv --no-config --ao=null --frames=1 --o=/tmp/frame.png \
  --demuxer-lavf-o=input_format=yuyv422,video_size=1920x1080,framerate=60 \
  av://v4l2:/dev/video0
```

A working 1080p60 capture writes a PNG of roughly 1 MB. A few KB means the frame is flat black: the Switch is off, asleep, undocked, or the HDMI cable is in the card's `OUT`.

`ioctl(VIDIOC_QBUF): Bad file descriptor` repeated on exit is the v4l2 demuxer returning buffers after the fd closed. It is teardown noise, not a capture failure.

## Audio

While a client streams, Sunshine makes its own `sink-sunshine-stereo` (or `-surround51`/`-surround71`) the default sink and records that sink's monitor. Anything playing into the default sink is heard. With no stream running, the default falls back to the null sink `sunshine-sink`.

HDMI carries the Switch's audio, so the card exposes it as a USB Audio source. A PipeWire loopback plays that source into the default sink:

```
alsa_input.usb-UltraSemi_USB3_Video_20210623-02.analog-stereo
  → capture-card-loopback-in → capture-card-loopback-out → default sink
```

`pw-link -l` shows the whole chain. `target.object` in the module is the node name WirePlumber derives from the card's USB serial, so a different capture card means a new name — and the symptom is video with silence.

The Switch home menu has no background music. Silence there is normal; start a game before concluding anything is broken.

**Mute:** press `Alt+M` on the Moonlight client to toggle the Switch's audio in the stream. The stream shows "Audio muted" or "Audio on" for 1.5 s. Each launch of the Switch app starts unmuted. Check the state by hand: `wpctl status`, find `capture-card-loopback-out`, then `wpctl get-volume <id>`.

## Steam

The **Steam** app opens Big Picture on sway workspace 2. Automation and Switch use workspace 1, so the two never share the stream. Module: `hosts/nixos/gmktec/steam.nix`.

- **Library:** `/mnt/backup/steam-library` on the T7 for big games (add it in Settings → Storage). The NVMe holds `/data`.
- **Controllers:** pads plugged into gmktec work through a udev rule (`OWNER="eric"`). A new brand that Steam shows as unregistered needs its vendor ID added there.
- **Ubisoft games:** the 2011 launcher they bundle talks to dead servers ("Failed to load configuration"). Install Ubisoft Connect into the game's prefix, as done for Driver San Francisco (app 33440):
  ```
  S=$HOME/.local/share/Steam; export STEAM_COMPAT_CLIENT_INSTALL_PATH=$S STEAM_COMPAT_DATA_PATH=$S/steamapps/compatdata/<appid> DISPLAY=:0 XDG_RUNTIME_DIR=/run/user/1000
  steam-run "$S/steamapps/common/Proton - Experimental/proton" run UbisoftConnectInstaller.exe /S
  ```
- **No game sound:** the game must play into the `sink-sunshine-*` sink marked `*` (default) in `wpctl status`. A game stuck on another sink was moved there by hand once, and WirePlumber remembers that. Fix it live with `pactl move-sink-input <id> @DEFAULT_SINK@` (from `nix shell nixpkgs#pulseaudio`).
- **Sway config changes** apply with `swaymsg reload` (the config lives at `/etc/sway/headless.conf`). A deploy no longer restarts the session.

## Before you change the module

The comments in `hosts/nixos/gmktec/sunshine.nix` explain each setting that looks wrong: why sway starts Sunshine, why `sunshine` wants PipeWire, why uinput and the udev rules exist, and why `eric` is in `audio`. Read them first. The `audio` group also affects the whole host: see [gmktec](../fleet/gmktec.md#how-it-differs-from-trigkey).

## Expect this latency

Roughly 50-90 ms end to end on the LAN: the card's own digitising, then one VAAPI encode, the network, and the client's decode. Fine for most single-player games, wrong for anything needing frame-accurate input.

Taking the capture raw removed the JPEG round trip that would otherwise add to this. The remaining big variable is the card.

## Troubleshooting

| Symptom | Cause |
|---------|-------|
| Host never appears in Moonlight | mDNS blocked. Add `192.168.0.51` by hand |
| PIN rejected | It expired. Click the tile for a new one |
| Mouse and keyboard do nothing | `swaymsg -t get_inputs` is empty. Restart `sunshine` after `sway-headless`, so its devices appear after sway's libinput backend is up, and check the udev rule gave eric the `libvirtualhid *` nodes. Sunshine renames them between releases; read the current names with `grep Name /proc/bus/input/devices`. When it works, `swaymsg -t get_seats` shows `capabilities: 3`. `Permission denied` lines for other `/dev/input/event*` in the sway log are normal |
| Blank grey screen on **Desktop** | Expected. `swayConfig` replaces sway's shipped `/etc/sway/config`, bindings included, and the session has no terminal |
| **Switch** fails: "Failed to start the specified application" | Another program holds `/dev/video0` and the `cardFree` prep-cmd refused the launch. `journalctl --user -t switch-capture-card-free` names the holder. `mpv` is a **Switch** session you disconnected from without quitting — Moonlight keeps the app running so you can resume it, and it keeps the card: quit the app from Moonlight, or `systemctl --user restart sunshine`. `AppRun.wrapped` is Pokémon Automation: `systemctl --user stop pokemon-automation`. Sunshine's own log says only `failed with code [1]` — it discards a prep-cmd's output. Without this check, mpv exited at once and Sunshine crashed (SEGV in its encoder) |
| Black screen on **Switch**, Desktop fine | No HDMI signal. Check the Switch is docked and awake, and that the cable is in the card's `IN` |
| Video but no audio | Either the home menu (silent by design) or `target.object` no longer matches the card's node name |
| No audio, and `wpctl status` lists no Sources | The running user manager does not have the `audio` group (gid 17). Check: `grep ^Groups /proc/$(pgrep -u eric -x pipewire)/status`. Fix: `sudo systemctl restart user@1000.service`. Linger starts sway and Sunshine again. Restarting only `pipewire` or `sway-headless` keeps the old groups |
| Stutter under load | Jellyfin shares `/dev/dri/renderD128`. A transcode and a stream compete |
| Keys do nothing on **Switch** | The overlay's status line says why. "Pokémon Automation has the board": stop PA. No overlay at all: `systemctl --user status ace-typer`, and check that the app was launched after the last Sunshine restart (the prep-cmd turns keys on). The Switch must read the board as player 1 |
