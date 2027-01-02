{
  description = "Izaac NixOS and Darwin Configuration";

  # No nixConfig block: accept-flake-config is off (see modules/core/system.nix),
  # so flake-provided settings would be ignored with a warning anyway. The
  # binary caches are pinned in each host's nix.settings instead.

  inputs = {
    nix-flatpak.url = "github:gmodena/nix-flatpak";
    nixpkgs.url = "github:nixos/nixpkgs/nixos-26.11";
    home-manager = {
      url = "github:nix-community/home-manager/release-26.11";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    sops-nix = {
      url = "github:Mic92/sops-nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    nix-packages = {
      url = "github:izaac/nix-packages";
      inputs.nixpkgs.follows = "nixpkgs";
      inputs.treefmt-nix.follows = "treefmt-nix";
    };
    tui-ping = {
      url = "github:izaac/tui-ping";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    tui-du = {
      url = "github:izaac/tui-du";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    tui-top = {
      url = "github:izaac/tui-top/v0.1.0";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    nixos-hardware = {
      url = "github:NixOS/nixos-hardware/master";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    disko = {
      url = "github:nix-community/disko";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    stylix = {
      url = "github:danth/stylix/release-26.11";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    treefmt-nix = {
      url = "github:numtide/treefmt-nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    darwin = {
      # Repo moved from LnL7 to the nix-darwin org; release branch must
      # match the nixpkgs release.
      url = "github:nix-darwin/nix-darwin/nix-darwin-26.11";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    claude-skills = {
      # Private repo, fetched over ssh so it stays private. Skill files
      # only, not a flake.
      url = "git+ssh://git@github.com/izaac/claude-skills";
      flake = false;
    };
    nix-index-database = {
      url = "github:nix-community/nix-index-database";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    microvm = {
      url = "github:microvm-nix/microvm.nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    luciole = {
      # Native Wayland file manager, not in nixpkgs yet.
      # Do NOT set inputs.nixpkgs.follows here: the upstream Cachix cache is
      # keyed to luciole's own pinned nixpkgs, any input override misses it.
      url = "github:noctalia-dev/luciole/cachix";
    };
  };

  outputs = inputs @ {
    self,
    nixpkgs,
    ...
  }: let
    supportedSystems = ["x86_64-linux" "aarch64-darwin"];
    systems = supportedSystems;
    forEachSystem = nixpkgs.lib.genAttrs systems;
    mkPkgs = system:
      import nixpkgs {
        inherit system;
        config.allowUnfree = true;
      };

    userConfig = import ./lib/user.nix;
    siteConfig = import ./lib/site.nix;

    coreModules = import ./lib/core-modules.nix;

    # Basenames (minus .nix) of modules/core/default.nix imports.
    coreDefaultImports =
      builtins.map (
        path:
          nixpkgs.lib.removeSuffix ".nix" (builtins.baseNameOf (builtins.toString path))
      )
      (import ./modules/core/default.nix).imports;

    # Keep modules/core/default.nix imports and lib/core-modules.nix in sync.
    coreModulesSyncCheck = pkgs:
      if
        builtins.sort builtins.lessThan coreDefaultImports
        != builtins.sort builtins.lessThan coreModules.all
      then throw "core-modules-sync: modules/core/default.nix imports [${nixpkgs.lib.concatStringsSep ", " coreDefaultImports}] but lib/core-modules.nix all has [${nixpkgs.lib.concatStringsSep ", " coreModules.all}]"
      else pkgs.writeText "core-modules-sync-check" "ok\n";

    profileCoreModules = profile: let
      evaluated = (import profile) {inherit (nixpkgs) lib;};
    in
      builtins.attrNames evaluated.mySystem.core;

    coreProfileCoverageMismatches = let
      expected = builtins.sort builtins.lessThan coreModules.profileManaged;
      # Covers core-managing profiles (workstation, server); laptop.nix is excluded (no mySystem.core enables).
      profiles = {
        workstation = ./modules/profiles/workstation.nix;
        server = ./modules/profiles/server.nix;
      };
      check = name: let
        actual = builtins.sort builtins.lessThan (profileCoreModules profiles.${name});
        format = names: nixpkgs.lib.concatStringsSep ", " names;
      in
        if actual == expected
        then null
        else "${name}: missing [${format (builtins.filter (m: !(builtins.elem m actual)) expected)}], unexpected [${format (builtins.filter (m: !(builtins.elem m expected)) actual)}]";
      results = builtins.filter (x: x != null) (builtins.map check (builtins.attrNames profiles));
    in
      results;

    # Require workstation and server profiles to decide every profile-managed module.
    coreProfileCoverageCheck = pkgs:
      if coreProfileCoverageMismatches != []
      then throw "core-profile-coverage: ${nixpkgs.lib.concatStringsSep "; " coreProfileCoverageMismatches}"
      else pkgs.writeText "core-profile-coverage-check" "ok\n";

    # Basic Memory is pinned in two places: the guest uvx command and the
    # generated-config template. Keep them equal; renderer --check already
    # ties the template to the generated opencode.jsonc.
    basicMemoryPin = file: text: let
      matches = builtins.filter builtins.isList (
        builtins.split "basic-memory@([A-Za-z0-9._+-]+)" text
      );
      versions = map (m: builtins.elemAt m 0) matches;
      unique = nixpkgs.lib.unique versions;
    in
      if versions == []
      then throw "version-pins: ${file} has no basic-memory@<version> pin"
      else if builtins.length unique != 1
      then throw "version-pins: ${file} must have a single basic-memory version, found: ${builtins.concatStringsSep ", " unique}"
      else builtins.head unique;

    basicMemoryGuestPin = basicMemoryPin "modules/agents/agentbox-guest.nix" (
      builtins.readFile ./modules/agents/agentbox-guest.nix
    );
    basicMemoryTemplatePin = basicMemoryPin "home/ai-agents/opencode/opencode.template.jsonc" (
      builtins.readFile ./home/ai-agents/opencode/opencode.template.jsonc
    );
    versionPinsCheck = pkgs:
      if basicMemoryGuestPin != basicMemoryTemplatePin
      then throw "version-pins: basic-memory pin mismatch: modules/agents/agentbox-guest.nix has ${basicMemoryGuestPin} but home/ai-agents/opencode/opencode.template.jsonc has ${basicMemoryTemplatePin}"
      else pkgs.writeText "version-pins-check" "basic-memory@${basicMemoryGuestPin}\n";

    # The standalone VM test flake pins nixpkgs by rev. Keep it equal to the
    # root flake.lock so the test exercises the same channel as the hosts.
    # `just sync-vm-test` updates both the url and the nested lock.
    # Coupling note: the root nixpkgs input is a channel tarball; its
    # locked.rev must still be a reachable github commit so the VM flake's
    # github:<rev> pin can lock.
    vmTestFlakeText = builtins.readFile ./tests/vm/nixos-init/flake.nix;
    vmTestPinMatches = builtins.filter builtins.isList (
      builtins.split "github:NixOS/nixpkgs/([0-9a-f]+)" vmTestFlakeText
    );
    vmTestNixpkgsRev =
      if builtins.length vmTestPinMatches != 1
      then throw "vm-nixpkgs-pin: tests/vm/nixos-init/flake.nix must have exactly one nixpkgs pin, found ${toString (builtins.length vmTestPinMatches)}"
      else builtins.elemAt (builtins.head vmTestPinMatches) 0;
    rootNixpkgsRev = (builtins.fromJSON (builtins.readFile ./flake.lock)).nodes.nixpkgs.locked.rev;
    vmNixpkgsPinCheck = pkgs:
      if vmTestNixpkgsRev != rootNixpkgsRev
      then throw "vm-nixpkgs-pin: tests/vm/nixos-init/flake.nix pins nixpkgs ${vmTestNixpkgsRev} but flake.lock has ${rootNixpkgsRev}; run 'just sync-vm-test'"
      else pkgs.writeText "vm-nixpkgs-pin-check" "${vmTestNixpkgsRev}\n";

    mkSystem = import ./lib/mkSystem.nix {
      inherit inputs userConfig siteConfig;
    };

    mkDarwin = import ./lib/mkDarwin.nix {
      inherit inputs userConfig siteConfig;
    };

    # Nixpkgs gprconfig locates the GNAT knowledge base relative to the
    # gnatmake bin dir on PATH. Wrap the gprbuild tools so the dev shell and
    # the SPARK core derivation both resolve nixpkgs GNAT on Mac and Linux.
    gprbuildNixFixed = pkgs:
      pkgs.symlinkJoin {
        name = "gprbuild-nixfix-${pkgs.gprbuild.version}";
        paths = [pkgs.gprbuild];
        postBuild = ''
          # wrapProgram's exec -a "$0" segfaults Linux gprbuild, so replace
          # the tools with plain wrappers that only prepend the GNAT bin dir.
          for tool in gprbuild gprconfig gprclean gprls gprinstall; do
            if [ -e "$out/bin/$tool" ]; then
              target=$(readlink -f "$out/bin/$tool")
              rm -f "$out/bin/$tool"
              cat > "$out/bin/$tool" <<EOF
          #!/bin/sh
          export PATH='${pkgs.gnat}/bin':"\$PATH"
          exec "$target" "\$@"
          EOF
              chmod +x "$out/bin/$tool"
            fi
          done
        '';
      };

    treefmtEval =
      forEachSystem (system:
        inputs.treefmt-nix.lib.evalModule (mkPkgs system) ./treefmt.nix);

    # Auto-discover hosts: any directory under hosts/ with a system.nix file
    # is automatically added to nixosConfigurations or darwinConfigurations.
    # Every declared system must be in supportedSystems; an unsupported value
    # fails eval naming the host and system instead of being silently dropped.
    # Linux hosts become nixosConfigurations, Darwin hosts darwinConfigurations.
    # See docs/adding-a-host.md for the full guide.
    hostDirs =
      nixpkgs.lib.filterAttrs (_name: type: type == "directory")
      (builtins.readDir ./hosts);

    hostSystems =
      nixpkgs.lib.mapAttrs
      (
        name: _: let
          system = import ./hosts/${name}/system.nix;
        in
          if builtins.elem system supportedSystems
          then system
          else throw "host-platform: host '${name}' declares unsupported system '${system}'; supported systems: ${nixpkgs.lib.concatStringsSep ", " supportedSystems}"
      )
      hostDirs;

    nixosHosts = nixpkgs.lib.filterAttrs (_name: system: nixpkgs.lib.hasSuffix "-linux" system) hostSystems;
    darwinHosts = nixpkgs.lib.filterAttrs (_name: system: nixpkgs.lib.hasSuffix "-darwin" system) hostSystems;

    nixosConfigurations = nixpkgs.lib.mapAttrs (name: system: mkSystem name system) nixosHosts;
    darwinConfigurations = nixpkgs.lib.mapAttrs (name: system: mkDarwin name system) darwinHosts;
  in {
    inherit nixosConfigurations darwinConfigurations;

    packages = forEachSystem (
      system: let
        extraPkgs = inputs.nix-packages.packages.${system} or {};
      in
        extraPkgs
        // {
          gcroots = import ./lib/gcroots.nix {
            inherit inputs;
            pkgs = mkPkgs system;
          };
        }
        // (nixpkgs.lib.optionalAttrs (system == "x86_64-linux") {
          iso = self.nixosConfigurations.canoe.config.system.build.isoImage;
          iso-niri = self.nixosConfigurations.canoe-niri.config.system.build.isoImage;
        })
    );

    formatter =
      forEachSystem (system:
        treefmtEval.${system}.config.build.wrapper);

    devShells = forEachSystem (system: let
      pkgs = mkPkgs system;
      pythonTooling = pkgs.python3.withPackages (ps: [ps.json5 ps.hypothesis ps.mypy]);
    in {
      default = pkgs.mkShell {
        packages =
          [
            treefmtEval.${system}.config.build.wrapper
            # Ada toolchain for the SPARK core work.
            (nixpkgs.lib.hiPrio pkgs.gnat)
            (gprbuildNixFixed pkgs)
            pkgs.alire
            # Strict Python tooling for scripts/*.py and property tests.
            pythonTooling
            pkgs.ruff
          ]
          ++ nixpkgs.lib.optionals (system == "x86_64-linux") (with pkgs; [
            gnat15Packages.gnatprove
            z3
            cvc5
          ])
          ++ (with pkgs; [
            nixd
            nil
            sops
            ssh-to-age
            age
            git
            just
            nix-init
            nix-melt
            nix-update
            nurl
          ]);
      };
    });

    checks = forEachSystem (system: let
      pkgs = mkPkgs system;
      mkEvalCheck = name: toplevel:
        pkgs.writeText "${name}-eval-check" (builtins.unsafeDiscardStringContext toplevel.drvPath);

      systemHosts = nixpkgs.lib.filterAttrs (_name: s: s == system) hostSystems;
      configurations =
        if system == "aarch64-darwin"
        then self.darwinConfigurations
        else self.nixosConfigurations;

      hostChecks =
        nixpkgs.lib.mapAttrs
        (
          name: _:
            mkEvalCheck name configurations.${name}.config.system.build.toplevel
        )
        systemHosts;
      opencodePython = pkgs.python3.withPackages (ps: [ps.json5]);
      opencodeToolingPython = pkgs.python3.withPackages (ps: [ps.json5 ps.hypothesis ps.mypy]);
      opencodeSparkCore = pkgs.stdenv.mkDerivation {
        pname = "opencode-spark-core";
        version = "0.1.0";
        src = ./scripts/spark;
        nativeBuildInputs = [pkgs.gnat (gprbuildNixFixed pkgs)];
        buildPhase = ''
          runHook preBuild
          gprbuild -p -P opencode_profiles_core.gpr
          runHook postBuild
        '';
        installPhase = ''
          runHook preInstall
          install -Dm755 obj/build/opencode_profiles_core $out/bin/opencode_profiles_core
          runHook postInstall
        '';
      };
    in
      hostChecks
      // {
        formatting = treefmtEval.${system}.config.build.check self;
        version-pins = versionPinsCheck pkgs;
        vm-nixpkgs-pin = vmNixpkgsPinCheck pkgs;
        core-modules-sync = coreModulesSyncCheck pkgs;
        core-profile-coverage = coreProfileCoverageCheck pkgs;
        # Caveman protocol guard: the rule must survive any instruction-file trim.
        # The pre-commit hook and `just check` assert the same sentences.
        caveman = pkgs.runCommandLocal "caveman-protocol-guard" {} ''
          grep -q 'You talk \*\*CAVEMAN\*\* to Chief' ${./AGENTS.md}
          grep -q 'Max 3 sentences' ${./AGENTS.md}
          grep -q 'Chat to Chief is caveman' ${./home/ai-agents/opencode/AGENTS.md}
          grep -q 'max 3 sentences' ${./home/ai-agents/opencode/AGENTS.md}
          grep -q 'kimi-k3.1-pro' ${./home/ai-agents/opencode/opencode.jsonc}
          grep -q 'minimax-m3' ${./home/ai-agents/opencode/roles.toml}
          touch $out
        '';
        # Offline structural validation of the tracked OpenCode config.
        opencode-config = pkgs.runCommandLocal "opencode-config-check" {src = ./.;} ''
          cd "$src"
          ${opencodePython}/bin/python3 scripts/render-opencode-config.py --check
          ${opencodePython}/bin/python3 scripts/validate-opencode-config.py \
            home/ai-agents/opencode/opencode.jsonc \
            home/ai-agents/opencode
          touch $out
        '';
        # Offline SPARK equivalence check: build the Ada CLI, compare to Python.
        opencode-spark-equivalence =
          pkgs.runCommandLocal "opencode-spark-equivalence-check" {
            src = ./.;
            nativeBuildInputs = [opencodePython];
            PYTHONDONTWRITEBYTECODE = "1";
          } ''
            cd "$src"
            ${opencodePython}/bin/python3 scripts/tests/opencode-spark-equivalence.py \
              --core ${opencodeSparkCore}/bin/opencode_profiles_core
            touch $out
          '';
        # Strict Python gate: ruff check, ruff format --check, mypy strict.
        opencode-lint =
          pkgs.runCommandLocal "opencode-lint-check" {
            src = ./.;
            nativeBuildInputs = [pkgs.ruff opencodeToolingPython];
          } ''
            cd "$src/scripts"
            ruff check --no-cache .
            ruff format --check --no-cache .
            ${opencodeToolingPython}/bin/python3 -m mypy \
              --cache-dir /dev/null \
              --config-file pyproject.toml .
            touch $out
          '';
        # Offline regression suite for renderer and validator behavior.
        opencode-regression = pkgs.runCommandLocal "opencode-regression-check" {src = ./.;} ''
          cd "$src"
          ${opencodePython}/bin/python3 scripts/tests/opencode-config-regression.py
          touch $out
        '';
        # Hypothesis property suite for OpenCode Python tooling.
        opencode-property =
          pkgs.runCommandLocal "opencode-property-check" {
            src = ./.;
            PYTHONDONTWRITEBYTECODE = "1";
          } ''
            cd "$src"
            ${opencodeToolingPython}/bin/python3 scripts/tests/opencode-profiles-property.py
            touch $out
          '';
        # Offline regression suite for treefmt formatters and repo excludes.
        treefmt-regression =
          pkgs.runCommandLocal "treefmt-regression-check" {
            src = ./.;
            TREEFMT_WRAPPER = "${treefmtEval.${system}.config.build.wrapper}/bin/treefmt";
            TREEFMT_CONFIG = "${treefmtEval.${system}.config.build.configFile}";
          } ''
            cd "$src"
            ${pkgs.python3}/bin/python3 scripts/tests/treefmt-regression.py
            touch $out
          '';
        # Offline unit tests for the pre-commit hook with shimmed git/nix.
        pre-commit-test =
          pkgs.runCommandLocal "pre-commit-test-check" {
            src = ./.;
            nativeBuildInputs = [pkgs.bash pkgs.hostname];
          } ''
            cd "$src"
            ${pkgs.python3}/bin/python3 scripts/tests/pre-commit-test.py
            touch $out
          '';
        # Lint every Python file in the flake source with ruff, offline.
        python-lint =
          pkgs.runCommandLocal "python-lint-check" {
            nativeBuildInputs = [pkgs.ruff];
            src = ./.;
          } ''
            cd "$src"
            find . -name '*.py' -print0 | xargs -0 --no-run-if-empty ruff check --no-cache
            touch $out
          '';
      }
      // (nixpkgs.lib.optionalAttrs (system == "x86_64-linux") {
        agentbox = mkEvalCheck "agentbox" self.nixosConfigurations.ninja.config.microvm.vms.agentbox.config.config.system.build.toplevel;
        # Post-quantum sops boot-decryption regression test.
        sopsPqBoot = import ./tests/sops-pq-boot.nix {
          inherit pkgs;
          inherit (inputs) sops-nix;
        };
      }));
  };
}
