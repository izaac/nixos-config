# Shared binary caches and CA blacklist for NixOS and nix-darwin hosts.
# Darwin hosts use `common` only; Linux hosts also add `noctalia`, which
# serves the Linux-only Noctalia shell.
{
  # Distrust roots associated with leaked eMudhra intermediate CA private keys
  # https://emudhra.we-have-a-problem.com/
  caCertificateBlacklist = [
    "Comodo AAA Services root"
    "emSign Root CA - G1"
  ];

  common = {
    substituters = [
      "https://cache.nixos.org"
      "https://izaac-nix.cachix.org"
    ];
    trusted-public-keys = [
      "cache.nixos.org-1:6NCHdD59X431o0gWypbMrAURkbJ16ZPMQFGspcDShjY="
      "izaac-nix.cachix.org-1:ff3lZcS/eWO6i3+BXAds6MbSnEzDe2HMWvTY2bcoXDk="
    ];
  };

  noctalia = {
    substituters = [
      "https://noctalia.cachix.org"
    ];
    trusted-public-keys = [
      "noctalia.cachix.org-1:pCOR47nnMEo5thcxNDtzWpOxNFQsBRglJzxWPp3dkU4="
    ];
  };
}
