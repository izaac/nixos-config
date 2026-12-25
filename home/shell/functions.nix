{
  pkgs,
  lib,
  ...
}: let
  cleanPath =
    if pkgs.stdenv.hostPlatform.isDarwin
    then "/etc/profiles/per-user/$USER/bin:/nix/var/nix/profiles/default/bin:$HOME/.nix-profile/bin:/usr/bin:/bin"
    else "/run/wrappers/bin:/etc/profiles/per-user/$USER/bin:/nix/var/nix/profiles/default/bin:/run/current-system/sw/bin:/usr/bin:/bin";
  # Data disk mount (hosts/ninja/disko.nix). _smart_eza drops slow git
  # status when listing under it.
  dataMount = "/mnt/data";
  # Linux-only kernel cache drop; omitted on Darwin.
  ksFn = lib.optionalString pkgs.stdenv.hostPlatform.isLinux ''ks() { sudo sh -c "sync; echo 1 > /proc/sys/vm/drop_caches" && echo "RAM cache cleared"; }'';
in {
  programs.zsh.initContent = ''
    # --- FUNCTIONS ---
    ${ksFn}
    ncl-full() { direnv prune && nh clean all --keep 10; }
    gpg-fix() { gpgconf --kill gpg-agent && rm -f ~/.gnupg/*.lock ~/.gnupg/public-keys.d/*.lock && echo 'GPG Fixed'; }

    # SSH without landing in the remote tmux session. The auto-attach in
    # home/shell/zsh.nix only fires when TMUX is empty, so presetting it makes
    # the remote shell skip tmux and start a plain interactive login instead.
    # Takes the same arguments as ssh.
    sshnt() {
      if [[ $# -eq 0 ]]; then
        echo "usage: sshnt [ssh options] <host> [command]" >&2
        return 1
      fi
      ssh -t "$@" 'TMUX=skip exec "$SHELL" -l'
    }

    # --- AI HELPERS ---
    monko() {
      if [[ $# -eq 0 ]]; then
        echo "Monko need words to think! Use: monko <what is wrong?>"
        return 1
      fi
      PATH="${cleanPath}" opencode run "Explain this like a caveman named Monko: $*"
    }

    ask-monko() {
      local last_cmd=$(fc -ln -1)
      echo "Monko looking at: $last_cmd"
      PATH="${cleanPath}" opencode run "I ran '$last_cmd' and it failed. Explain why like a caveman named Monko and suggest a fix."
    }

    # --- OpenCode Wrapper ---
    ai() {
      if [[ $# -eq 0 ]]; then
        PATH="${cleanPath}" opencode
      else
        PATH="${cleanPath}" opencode run "$*"
      fi
    }

    # --- Nix Generation Diff ---
    nv-sys() {
      nvd diff "$(command ls -vd /nix/var/nix/profiles/system-*-link | tail -2)"
    }

    # --- Fast Package Search ---
    nqs() {
      if [[ $# -eq 0 ]]; then
        echo "Usage: nqs <query...>"
        return 2
      fi
      nh search --limit 50 "$@"
    }

    # --- Smart Eza ---
    _smart_eza() {
      if [[ "$PWD" == *"${dataMount}"* ]] || [[ "$*" == *"${dataMount}"* ]]; then
        local args=()
        for arg in "$@"; do
          [[ "$arg" != "--git" ]] && [[ "$arg" != "-g" ]] && args+=("$arg")
        done
        command eza --icons=never --color=never "''${args[@]}"
      else
        command eza --icons=auto "$@"
      fi
    }

    # --- Recursive Cat (text files only) ---
    catr() {
      local target="''${1:-.}"
      fd --type f --hidden --exclude .git . "$target" --exec sh -c '
        case "$(head -c 512 "$1" | LC_ALL=C tr -d "[:print:][:space:]")" in
          "") echo "================================================================================";
              echo "FILE: $1";
              echo "================================================================================";
              cat "$1"; echo;;
        esac' _ {}
    }

    # --- Project Initializers ---
    ninit() {
      local ver="''${1:-}"
      local target="node"
      if [ -n "$ver" ]; then target="node_$ver"; fi
      cat <<ENVRC > .envrc
    use_dotflake "$target"
    watch_file package.json
    watch_file yarn.lock
    watch_file pnpm-lock.yaml
    if [ -f "package.json" ] && [ ! -d "node_modules" ]; then
      if [ -f "pnpm-lock.yaml" ]; then pnpm install;
      elif [ -f "yarn.lock" ]; then yarn install;
      else npm install; fi
    fi
    ENVRC
      direnv allow
    }

    pinit() {
      cat <<'ENVRC' > .envrc
    use_dotflake python
    watch_file requirements.txt
    watch_file pyproject.toml
    if [ -f "pyproject.toml" ] || [ -f "requirements.txt" ]; then
      if [ ! -d ".venv" ] && [ -f "requirements.txt" ]; then
        uv venv && uv pip install -r requirements.txt
      fi
    fi
    ENVRC
      direnv allow
    }

    rinit() {
      cat <<'ENVRC' > .envrc
    use_dotflake rust
    watch_file Cargo.toml
    watch_file Cargo.lock
    ENVRC
      direnv allow
    }

    cinit() {
      cat <<'ENVRC' > .envrc
    use_dotflake c
    watch_file CMakeLists.txt
    watch_file Makefile
    ENVRC
      direnv allow
    }

    cppinit() {
      cat <<'ENVRC' > .envrc
    use_dotflake cpp
    watch_file CMakeLists.txt
    watch_file Makefile
    ENVRC
      direnv allow
    }
  '';
}
