# Third-party components

| Component | Version | License | Source |
|---|---|---|---|
| PTLib | v2_20_1 | MPL 1.0 | https://github.com/OpalVoip/ptlib |
| OPAL | v3_20_1 | MPL 1.0 | https://github.com/OpalVoip/opal |
| OPAL SpanDSP fax plugin (`spandsp_fax.cpp`) | v3_20_1 | LGPL 2.1 | OPAL tree |
| OPAL G.722 plugin | v3_20_1 | MPL 1.0 (wrapper), LGPL 2.1 (VoIPCodecs G.722 code) | OPAL tree |
| t38modem | branch `opal3_20-compatibility` + `patches/t38modem-windows.patch` | MPL 1.0 | https://github.com/hehol/t38modem |
| spandsp | master `6cbbb6a` + `patches/spandsp-t38-gateway-indicator-pending.patch` | LGPL 2.1 (library) | https://github.com/freeswitch/spandsp |
| libjpeg | 8d | IJG license | https://www.ijg.org/ |
| libtiff | 3.8.2 (bundled with OPAL) | libtiff (BSD-style) | OPAL tree |
| OpenSSL | 3.x via vcpkg | Apache 2.0 | https://www.openssl.org/ |
| expat | via vcpkg | MIT | https://libexpat.github.io/ |
| Microsoft Visual C++ runtime | VC143 | Visual Studio redistributable terms | Visual Studio 2022 |

This software is based in part on the work of the Independent JPEG Group.

spandsp is shipped as a separate `spandsp.dll`, so it can be replaced by the
user. The LGPL code in the plugins is open source as well: the complete source
of every binary in the release zip is this repository at the release tag,
with its pinned submodules and `patches/`.

No GPL code is built into the binaries (the GPL parts of spandsp are its test
suite and tools, which are not built).

The full license texts are in the `licenses\` folder of the release zip.
