# Vendored Zsign core

Source: https://github.com/zhlynn/zsign at commit `9299685bab7ef99827e06e5dfda93af747386590` (MIT, see `LICENSE`).

Only the Mach-O signing core is included. Bundle traversal, archive handling, certificate
checks and the command line tool are not: RaySign implements those itself in Swift.

Local changes. The first three are marked `RaySign:` in the source:

1. `archo.h` / `archo.cpp`: the executable segment limit is stored per slice. Upstream keeps it in
   one static variable, so every slice of a universal binary got the last slice's value.
2. `openssl.h`: the identity members are public so the bridge can pass a key that is already in
   memory. Upstream loads the key and password from files.
3. `signing.cpp`: the debug printer no longer starts the external `csreq` tool through `popen`.
4. `common/log.cpp` is replaced by `../zlog.cpp`, which records errors instead of printing them.
5. OpenSSL is included as `<OpenSSL/…>`, the exact name of its framework, so it is also found on a
   case-sensitive disk.
