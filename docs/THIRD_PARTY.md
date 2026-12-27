# Third-party components

| Component | Version | License | Used for |
|---|---|---|---|
| [Zsign](https://github.com/zhlynn/zsign) | commit `9299685` | MIT | Signing Mach-O binaries |
| [OpenSSL](https://www.openssl.org), packaged by [krzyzanowskim](https://github.com/krzyzanowskim/OpenSSL) | 3.6.5000 | Apache 2.0 | P12 files, certificates, CMS |
| [minizip](https://github.com/madler/zlib/tree/develop/contrib/minizip) | vendored | zlib | ZIP files |
| [ElleKit](https://github.com/tealbathingsuit/ellekit) | 1.2, commit `1017a0d` | BSD 3-Clause | Added to signed apps whose dylibs need CydiaSubstrate |

The full license texts are in `App/Resources/Licenses` and in the app under Settings, About. The changes to Zsign are listed in `RaySignKit/Sources/CSigner/zsign/README.md`. ElleKit's code is unchanged; `Scripts/build-ellekit.sh` builds `App/Resources/ElleKit` from it.

XcodeGen (MIT) is used while building and isn't part of the app.
