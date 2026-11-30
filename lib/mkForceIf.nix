# Helpers for common lib.mkForce patterns across modules and hosts.
# Usage:
#   specialArgs = { inherit (import ./lib/mkForceIf.nix) mkForceIf mkForceManyIf; };
#   Then in module config: config = { myOption = mkForceIf condition value; };
{lib, ...}: let
  # The branches must be selected, not merged. Both mkIf results are attrsets
  # with the same keys, so `//` is right-biased and always kept the
  # condition == false side, silently discarding the forced value whenever the
  # condition was true.
  mkForceIf = condition: value:
    if condition
    then lib.mkForce value
    else value;

  # Apply mkForce to multiple values with same condition.
  mkForceManyIf = condition: values:
    lib.mapAttrs (_n: v: mkForceIf condition v) values;

  # Conditionally enable/disable a service with mkForce.
  # Usage: serviceForceIf condition "serviceName" true/false
  serviceForceIf = condition: name: enabled: {systemd.services.${name}.enable = mkForceIf condition enabled;};

  # Conditionally set kernel parameter with mkForce.
  kernelParamForceIf = condition: param:
    mkForceIf condition param;

  # Conditionally set sysctl with mkForce (returns value directly).
  sysctlForceIf = condition: _name: value: mkForceIf condition value;
in {
  inherit mkForceIf mkForceManyIf serviceForceIf kernelParamForceIf sysctlForceIf;
}
