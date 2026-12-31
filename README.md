# t38modem for Windows (PTLib 2.20.1 / OPAL 3.20.1 / spandsp)

A Windows x64 build of [t38modem](https://github.com/hehol/t38modem) on the current
OPAL/PTLib releases. It includes the SpanDSP fax plugin (T.38 <-> G.711 gateway)
and the G.722 plugin. Together with [com0com](https://com0com.sourceforge.net/),
it gives fax applications such as VentaFax, WinFax or HylaFAX-on-Windows a
class 1 fax modem on a COM port that talks SIP + T.38, with G.711 fallback.

Tested with VentaFax over com0com and a SIP proxy (Sipwise NGCP), in both directions:
V.17 14400 with ECM, V.29 9600 without ECM, and G.711 at call start with a re-INVITE
to T.38.

The repository has no copies of the upstream sources. It contains:

- `ptlib`, `opal`, `t38modem`, `spandsp`: git submodules pinned to the tested commits
- `patches/t38modem-windows.patch`: Win64 fixes for t38modem
- `patches/spandsp-t38-gateway-indicator-pending.patch`: t38_gateway fix, see below
- `msvc/t38modem_2022.vcxproj`: VS2022 x64 project for t38modem
- `build.ps1`: builds the whole chain and packs `dist\t38modem-win-x64.zip`
- `build-linux.sh`: the same for Linux

Prebuilt binaries are in [Releases](../../releases).

## Build

Requirements:

- Visual Studio 2022 or Build Tools 2022, with the "Desktop development with C++" workload
- Git for Windows
- [.NET Framework 4.7.2 Developer Pack](https://go.microsoft.com/fwlink/?linkid=874338). OPAL's
  solution contains a C# project, and without the pack the build stops with MSB3644.
- Internet access, for vcpkg (OpenSSL, expat) and libjpeg from ijg.org

```powershell
git clone --recursive https://github.com/lexxua/t38modem-windows
cd t38modem-windows
powershell -ExecutionPolicy Bypass -File build.ps1
```

`-From <step>` restarts from a step: `deps`, `ptlib`, `opal`, `spandsp`, `g722`,
`t38modem` or `pack`. `-VcpkgRoot` lets you use an existing vcpkg. Logs go to `logs\`.

GitHub Actions (`.github/workflows/build.yml`) runs the same build on `windows-2022`.
The zip is uploaded as an artifact, and on a `v*` tag it is also attached to a release.

### Linux

The same submodules and patches also build on Linux. Everything stays in the tree,
nothing is installed:

```sh
git clone --recursive https://github.com/lexxua/t38modem-windows
cd t38modem-windows
./build-linux.sh      # build dependencies are listed at the top of the script
```

Tested on Debian 13 (gcc 14).

### Debian packages

`build-deb.sh` builds four packages that install everything under `/opt/t38modem`.
No libraries go to `/usr/lib` or `/etc/ld.so.conf.d`, because they are found
through RUNPATH. Distribution packages such as `libspandsp2t64` are not affected.
`t38modem-next` also adds a systemd unit and `/etc/t38modem/` (see below).

| Package | Content |
|---|---|
| `spandsp-next` | `/opt/t38modem/spandsp`: spandsp with the t38_gateway patch |
| `ptlib-next` | `/opt/t38modem/ptlib`: PTLib 2.20.1 |
| `opal-next` | `/opt/t38modem/opal`: OPAL 3.20.1 with the SpanDSP fax and G.722 plugins |
| `t38modem-next` | `/opt/t38modem/bin/t38modem` |

Prebuilt packages for Debian trixie (amd64) are attached to each release:

```sh
apt install ./spandsp-next_*.deb ./ptlib-next_*.deb ./opal-next_*.deb ./t38modem-next_*.deb
/opt/t38modem/bin/t38modem --ptty +/dev/ttyx0 ...   # plugins are found automatically
```

#### systemd

`t38modem-next` ships a template unit, `t38modem@.service`, that works like
`openvpn@.service`: each instance reads its options from `/etc/t38modem/<name>.conf`.

```sh
cp /etc/t38modem/example.conf /etc/t38modem/office.conf
editor /etc/t38modem/office.conf
systemctl enable --now t38modem@office
journalctl -u t38modem@office -f
```

The config file sets one variable:

```sh
T38MODEM_OPTS='--no-audio --ptty +/dev/ttyT38-0 --sip-listen udp$0.0.0.0:5060 --sip-proxy <user>:<password>@<registrar> --sip-register <user>@<registrar>,<password> --route t38:.*=sip:<dn>@<registrar> --route sip:.*=t38:<dn>'
```

- Keep the single quotes, so systemd does not expand the `$` in `udp$...`. Keep the
  options on one line; they are split on spaces.
- For several lines, add one file per line. Each needs its own `--ptty` device and
  its own `--sip-listen` port.
- The service runs as root, because t38modem creates the `/dev/ttyT38-*` links. The
  unit starts before `hylafax.service`, so faxgetty finds the device at boot.
- `/etc/t38modem` is `0750` and the files are `0640`, because they hold the SIP
  password. At trace level 3 (`-ttt`) and above the journal shows the password too.
- `example.conf` is a conffile: upgrades keep your changes. An upgrade restarts the
  running instances; removing the package stops them.

## Run

```bat
set PTLIBPLUGINDIR=%~dp0plugins
t38modem.exe --ptty \\.\CNCB0 ^
    --user <user> ^
    --sip-proxy <user>:<password>@<registrar> ^
    --sip-register <user>@<registrar>,<password> ^
    --sip-listen udp$<local-ip>:7060 ^
    --route "t38:.*=sip:<dn>@<registrar>" ^
    --route "sip:.*=t38:<dn>" ^
    -ttt -o trace.log
```

`--ptty` is the t38modem end of a com0com pair. The fax application opens the other
end, for example `CNCA0`, mapped to `COM5`.

### Differences from the old t38modem manuals

- **Route prefixes.** In 4.6.x the modem endpoint is `t38:`, or `fax:` with
  `--audio`. It is no longer `modem:`. With `modem:` routes:
  - incoming calls fail with "Could not find endpoint for protocol modem", loop back
    to the proxy and end with 403;
  - outgoing INVITEs get the COM port as host: `sip:<dn>@%5C%5C.%5CCOM4`.
- `--username` is now `-u/--user`. `-p` is now the password; modem ports use `--ptty`.
- The route option `OPAL-No-Force-T38-Mode` no longer exists. Not forcing T.38 is the
  default. To force it, use `--force-fax-mode`. To switch to T.38 on CED as the caller,
  use `-e/--switch-on-ced`.
- At trace level 3 and above, the `args:` line in the trace log shows the SIP
  passwords in clear text.

## What was needed to build this on Windows

- **t38modem**
  - Notifiers were declared with `INT`. That is `intptr_t` on Unix but a 32 bit
    `int` on Win64, so they now use `P_INT_PTR`.
  - `OPAL_VERSION`/`PTLIB_VERSION` are bare tokens in the configure.exe generated
    headers, so the version string is now built from the `*_MAJOR/MINOR/PATCH` macros.
  - New x64 VS2022 project. Note: putting `$(ProjectDir)..` on the include path
    shadows `<opal/manager.h>`.
- **PTLib**
  - Needs OpenSSL and expat. Without them `speech_deep.cxx` does not compile, because
    PWebSocket has no guard.
  - vcpkg is imported per build through `ForceImportBefore/AfterCppTargets`, with no
    global `vcpkg integrate`.
  - `MergeSym` is enabled only for Release|Win32 in the solution, so it is built as
    x64 first and put on `PATH`.
- **OPAL**
  - The solution uses folders, so `-t:OPAL_DLL` is not found. `opal_dll_2022.vcxproj`
    is built directly.
- **SpanDSP plugin**
  - The libjpeg download URL in the pre-build step (files.freeswitch.org) returns 404.
    jpeg-8d comes from ijg.org instead, with a sha256 check.
  - libtiff 3.8.2 is the copy bundled with OPAL.
  - The pre-build step skips everything once `spandsp\` exists, including copying the
    MSVC `config.h` and `spandsp.h`, so `build.ps1` copies them.

## spandsp t38_gateway patch

In ECM mode, a T.38 sender can send an empty V.17 training burst right before a
V.21 control frame. In that case the t38_gateway HDLC transmitter stays at the
"underflow, next is an indicator" state with nothing to send, and sends idle flags
forever. The queued modem change is never applied and the G.711 side times out.
The patch stops the HDLC modem when the next queued item is an indicator.

## Licenses

The build scripts and documentation are MIT. Patches are under the license of the
project they modify. See [THIRD-PARTY.md](THIRD-PARTY.md) for the components and
their licenses.
