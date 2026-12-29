t38modem 4.6.2 for Windows x64, built on PTLib 2.20.1 / OPAL 3.20.1
=====================================================================

Built with Visual Studio 2022 (v143), Release x64. Source: https://github.com/lexxua/t38modem-windows

Contents
--------
t38modem.exe, t38modem.pdb   t38modem, hehol/t38modem branch opal3_20-compatibility
                             (PR #12) plus t38modem-windows.patch
ptlib64.dll                  PTLib v2_20_1
opal64.dll                   OPAL v3_20_1 (SIP, T.38, G.711, RFC 2833; H.323 is not built)
libssl-3-x64.dll,
libcrypto-3-x64.dll,
libexpat.dll                 OpenSSL 3 and expat from vcpkg (x64-windows)
spandsp.dll                  spandsp (freeswitch/spandsp 6cbbb6a) WITH the t38_gateway ECM fix
                             (hdlc_underflow_handler, "HDLC shutdown (indicator pending)")
vcruntime140*.dll,
msvcp140.dll                 app-local MSVC runtime, so no VC++ Redistributable is needed
plugins\SpanDSPFax_ptplugin.dll  T.38 <-> PCM gateway; this is what makes G.711 fax work
plugins\G722_ptplugin.dll    G.722 codec plugin (see note below)
plugins\spandsp.dll, plugins\vcruntime140*.dll, plugins\msvcp140.dll
                             copies the plugins load from plugins\ (PTLib loads plugins with
                             LOAD_WITH_ALTERED_SEARCH_PATH); without them G.711 fax fails with 488
licenses\                    license texts, THIRD-PARTY.md and the applied patches

Source code: https://github.com/lexxua/t38modem-windows (the release tag,
with its pinned submodules and patches/, is the complete corresponding source).
This software is based in part on the work of the Independent JPEG Group.

Run
---
The plugins are found through PTLIBPLUGINDIR:

  set PTLIBPLUGINDIR=%~dp0plugins
  t38modem.exe --ptty \\.\CNCB0 ^
      --user <user> ^
      --sip-proxy <user>:<password>@<registrar> ^
      --sip-register <user>@<registrar>,<password> ^
      --sip-listen udp$<local-ip>:7060 ^
      --route "t38:.*=sip:<dn>@<registrar>" ^
      --route "sip:.*=t38:<dn>" ^
      -ttt -o trace.log

IMPORTANT: route prefixes. In t38modem 4.6.x the modem endpoint prefix is
"t38:" (default) or "fax:" (with --audio / --disable-t38-mode). The "modem:"
prefix from the old ReadMe / michaaa manual no longer exists. With "modem:"
routes, incoming calls fail ("Could not find endpoint for protocol modem",
then looped back to the proxy, giving 403), and outgoing INVITEs get the COM port
name as the host (sip:<dn>@%5C%5C.%5CCOM4).

G.711-only modem variant:
      --audio --route "fax:.*=sip:<dn>@<registrar>" --route "sip:.*=fax:<dn>"

Other CLI changes vs. old t38modem: --username became -u/--user, -p is now the
password (modem ports are --ptty). The route option OPAL-No-Force-T38-Mode does not
exist. Not forcing is the default; use --force-fax-mode to force, or
-e/--switch-on-ced to switch to T.38 on CED as caller.

Security: at trace level 3+ the "args:" line in the trace log contains the
--sip-proxy / --sip-register passwords in clear text.

--ptty takes the t38modem end of a com0com pair. The fax application (VentaFax and
so on) opens the other end (for example CNCA0 = COM5). That port must not be in use
by anything else, for example FreeSWITCH mod_spandsp.

Media formats offered: G.711-uLaw, G.711-ALaw, RFC 2833, T.38 (startup prints
"Media Formats: ...").

G.722
-----
G722_ptplugin.dll loads, but t38modem itself limits the media formats to
G.711 + fax + userinput (opal/manager.cxx: FormatMask = "!G.711*", "!@fax",
"!@userinput"). To offer G.722 as well, add "!G.722*" to that mask. A fax will not
survive G.722 (wideband ADPCM), so this is useful only for the audio phase.

Build notes / problems found
----------------------------
PTLib 2.20.1
  * The configure defaults to -std=c++03, which fails with gcc 14 (PAutoPtr get()).
    On Linux use --enable-cpp17.
  * Windows: OpenSSL and expat come from vcpkg in external\vcpkg.
    The include and lib paths are passed per build, with no global
    "vcpkg integrate":
      /p:ForceImportBeforeCppTargets=...\vcpkg.props
      /p:ForceImportAfterCppTargets=...\vcpkg.targets
  * Without OpenSSL, speech_deep.cxx does not compile (PWebSocket has no guard).
  * MergeSym is enabled only for Release|Win32 in ptlib_2022.sln. Build it as x64 and
    put it into ptlib\lib (on the PATH), or the DLL .dtf step fails with 9009.
OPAL 3.20.1
  * Linux: --disable-video breaks the build (m_videoContentRole,
    mediasession.h:972). Build with video enabled.
  * Windows: opal_dll_2022.vcxproj needs the .NET Framework 4.7.2 Developer Pack.
  * fax_spandsp: the pre-build downloads jpegsrc.v8d from files.freeswitch.org, which
    now returns 404. Use https://www.ijg.org/files/jpegsrc.v8d.tar.gz as .\jpeg
    (with jconfig.vc copied to jconfig.h), and the bundled tiff-3.8.2 as .\tiff
    (with tiffconf.h.vc and tif_config.h.vc copied). The spandsp sources were taken
    from freeswitch/spandsp with patches/spandsp-t38-gateway-indicator-pending.patch, with msvc\config.h and spandsp.h
    copied in.
t38modem (t38modem-windows.patch)
  * The OnEngineCallback, OnTimerCallback and OnMyCallback notifiers were
    declared with INT. INT is intptr_t on Unix, but a 32 bit int on Win64,
    so they now use P_INT_PTR.
  * OPAL_VERSION/PTLIB_VERSION are bare tokens in the Windows generated config
    headers, so the version string is built from the *_MAJOR, *_MINOR and
    *_PATCH macros.
  * The 2010 vcxproj is Win32-only and lists files that no longer exist, so it
    is replaced by t38modem_2022.vcxproj.
