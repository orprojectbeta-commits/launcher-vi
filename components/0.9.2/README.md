# Launcher VI — Windows runtime 0.9.2

Unofficial build from [XBytez32/vodka](https://git.gtahub.st/XBytez32/vodka/commit/4565204bd0c4d149b9228b61f48ae8403b474acb), GPL-3.0-or-later. The exact upstream sources are in source.zip. See LICENSE and licenses in the package. Launcher VI renamed the executable and replaced its icon. The custom settings panel is distributed with the launcher.

Extract source.zip to source. From source run cargo build --release --locked -p larp --target x86_64-pc-windows-msvc with the specified Rust toolchain and Windows SDK x64 DXC. From this directory run ./verify.ps1 then python build.py on Windows to package the runtime.
