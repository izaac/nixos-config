# NixOS VM test proving sops-nix decrypts a post-quantum (ML-KEM-768 + X25519)
# age secret via sops.age.keyFile, with sops.age.sshKeyPaths and
# sops.gnupg.sshKeyPaths both emptied so no classical host key is imported.
#
# Scope note: this exercises the sops-install-secrets mechanism (the exact
# binary and manifest production uses). On the real ninja host, decryption runs
# from initrd-nixos-activation (useSystemdActivation = false there); that boot
# timing is verified separately with `nixos-rebuild dry-activate` on the host,
# not by this test. The decryption path (keyFile -> SOPS_AGE_KEY_FILE -> age)
# is identical in both.
#
# The identities and the encrypted fixture are throwaway: they are generated
# fresh in the sandbox for each build. No real secret or key is committed.
{
  pkgs,
  sops-nix,
  ...
}: let
  # Throwaway PQ identity, generated per build. Never a real secret.
  pqKey = pkgs.runCommand "pq-test-key" {nativeBuildInputs = [pkgs.age];} ''
    ${pkgs.age}/bin/age-keygen -pq -o "$out"
  '';
  pqRecipient = pkgs.runCommand "pq-test-recipient" {nativeBuildInputs = [pkgs.age];} ''
    ${pkgs.age}/bin/age-keygen -y "${pqKey}" > "$out"
  '';

  # Throwaway classical X25519 identity, so the fixture carries a classical
  # recipient alongside the PQ one, like production files do. It is never
  # provisioned into the machine, so decryption can only succeed via PQ.
  classicalKey = pkgs.runCommand "classical-test-key" {nativeBuildInputs = [pkgs.age];} ''
    ${pkgs.age}/bin/age-keygen -o "$out"
  '';
  classicalRecipient = pkgs.runCommand "classical-test-recipient" {nativeBuildInputs = [pkgs.age];} ''
    ${pkgs.age}/bin/age-keygen -y "${classicalKey}" > "$out"
  '';

  # A sops file encrypted to both the PQ and the classical recipient, built
  # through a creation rule exactly like production .sops.yaml does (a plain
  # `--age` flag would keep only the last recipient).
  secretFile =
    pkgs.runCommand "pq-test-secret.yaml" {
      nativeBuildInputs = [pkgs.sops];
    } ''
      printf 'testSecret: pq-boot-ok\n' > plain.yaml
      pq="$(cat ${pqRecipient})"
      cl="$(cat ${classicalRecipient})"
      cat > .sops.yaml <<EOF
      creation_rules:
        - path_regex: plain\.yaml\$
          key_groups:
            - age:
                - $pq
                - $cl
      EOF
      ${pkgs.sops}/bin/sops --encrypt \
        --input-type yaml --output-type yaml \
        --encrypted-regex '^testSecret$' \
        plain.yaml > "$out"
    '';
in
  pkgs.testers.nixosTest {
    name = "sops-pq-boot";

    nodes.machine = {...}: {
      imports = [sops-nix.nixosModules.sops];

      # Generate host keys so the hidden sshKeyPaths/gnupg.sshKeyPaths defaults
      # would fire if they were not explicitly emptied.
      services.openssh.enable = true;

      sops = {
        defaultSopsFile = secretFile;
        defaultSopsFormat = "yaml";
        age.keyFile = "/var/lib/sops-nix/key.txt";
        age.sshKeyPaths = [];
        gnupg.sshKeyPaths = [];
        useSystemdActivation = true;
        # The fixture is generated at build time, so it cannot be validated at
        # evaluation time. Runtime decryption is what this test exercises.
        validateSopsFiles = false;
        secrets.testSecret = {mode = "0600";};
      };
    };

    testScript = ''
      start_all()
      machine.wait_for_unit("multi-user.target")

      # No identity at the keyFile path yet, so no secret may be produced.
      machine.fail("test -e /run/secrets/testSecret")

      # Provision the PQ identity out of band, exactly like production, then
      # run the same sops-install-secrets unit that carries the keyFile in its
      # manifest. Decryption succeeds only via the PQ key: the classical
      # recipient has no identity in the machine.
      machine.succeed("install -D -m 600 ${pqKey} /var/lib/sops-nix/key.txt")
      machine.succeed("systemctl restart sops-install-secrets")
      machine.succeed("grep -qx 'pq-boot-ok' /run/secrets/testSecret")
    '';
  }
