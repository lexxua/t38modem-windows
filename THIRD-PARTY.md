# Third-party components

| Component | Version | License | Source |
|---|---|---|---|
| PTLib | v2_20_1 | MPL 1.0 | https://github.com/OpalVoip/ptlib |
| OPAL (incl. SpanDSP fax and G.722 plugins) | v3_20_1 | MPL 1.0 (plugins: see their headers) | https://github.com/OpalVoip/opal |
| t38modem | branch `opal3_20-compatibility` + `patches/t38modem-windows.patch` | MPL 1.0 | https://github.com/hehol/t38modem |
| spandsp | master `6cbbb6a` + `patches/spandsp-t38-gateway-indicator-pending.patch` | LGPL 2.1 (library) | https://github.com/freeswitch/spandsp |
| libjpeg | 8d | IJG license | https://www.ijg.org/ |
| libtiff | 3.8.2 (bundled with OPAL) | libtiff (BSD-style) | OPAL tree |
| OpenSSL | 3.x via vcpkg | Apache 2.0 | https://www.openssl.org/ |
| expat | via vcpkg | MIT | https://libexpat.github.io/ |
| Microsoft Visual C++ runtime | VC143 | Visual Studio redistributable terms | Visual Studio 2022 |

spandsp is shipped as a separate `spandsp.dll`, so it can be replaced by the
user; its complete source and the applied patch are in this repository
(`spandsp` submodule + `patches/`).
