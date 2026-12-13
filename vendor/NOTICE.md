# Bundled video tools

FLV conversion uses the FFmpeg and FFprobe 9.1 command-line programs, in separate processes.

Project: https://ffmpeg.org/
Static macOS builds: https://ffmpeg.martin-riedl.de/
Build scripts and source/build recipes: https://git.martin-riedl.de/ffmpeg/build-script
FFmpeg source: https://ffmpeg.org/releases/ffmpeg-9.1.tar.xz
Licensing: https://ffmpeg.org/legal.html

The fetch script pins each architecture's build and verifies downloads against the publisher's SHA256 checksums. Per-download URLs and hashes are recorded beside the development binaries. See each bundled executable's `-L` and `-buildconf` output for its license and enabled components. These third-party tools retain their own licenses and copyrights.

This app is built for local personal use. Public redistribution of these third-party binaries requires supplying their applicable license notices and corresponding source for the precise builds and linked components.
