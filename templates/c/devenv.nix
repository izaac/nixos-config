{
  pkgs,
  lib,
  config,
  ...
}: {
  # https://devenv.sh/languages/
  languages.c = {
    enable = true;
    # Devenv 2.0: Enable out-of-the-box language server
    lsp.enable = true;
  };

  # https://devenv.sh/packages/
  packages = with pkgs;
    [
      # Build tools
      cmake
      ninja
      pkg-config
      gnumake

      # Debugging
      gdb

      # Common libraries (add/remove as needed per project)
      openssl
      zlib
      curl
      sqlite

      # Documentation
      doxygen
    ]
    ++ lib.optionals pkgs.stdenv.hostPlatform.isLinux [valgrind];

  # https://devenv.sh/scripts/
  scripts = {
    build.exec = "cmake -B build -G Ninja && ninja -C build";
    clean.exec = "rm -rf build";
    test.exec = "cd build && ctest";
    debug.exec = "gdb ./build/main";
  };

  # Environment variables for C development
  env = {
    # Ensure pkg-config can find libraries
    PKG_CONFIG_PATH = lib.makeSearchPath "lib/pkgconfig" config.packages;
  };

  enterShell = ''
    echo ""
    echo "C Development Environment"
    echo "  GCC:     $(gcc --version | head -1)"
    echo "  CMake:   $(cmake --version | head -1)"
    echo "  GDB:     $(gdb --version | head -1)"
    echo ""
    echo "Available commands:"
    echo "  build  - Build project with CMake + Ninja"
    echo "  clean  - Remove build directory"
    echo "  test   - Run tests with CTest"
    echo "  debug  - Launch GDB"
    echo ""
    echo "Included libraries: openssl, zlib, curl, sqlite"
    echo "Add more in devenv.nix packages = [ ... ]"
    echo ""
  '';
}
