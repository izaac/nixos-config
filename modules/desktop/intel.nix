{
  config,
  lib,
  ...
}: let
  cfg = config.mySystem.desktop.intel;
in {
  options.mySystem.desktop.intel = {
    enable = lib.mkEnableOption "Shared Intel Arc / Xe GPU driver baseline";
  };

  config = lib.mkIf cfg.enable {
    services.xserver.videoDrivers = ["modesetting"];

    # The VA-API / VPL / Level-Zero package set is not repeated here: the host
    # sets hardware.intelgpu (nixos-hardware), which derives both extraPackages
    # and extraPackages32 from vaapiDriver/computeRuntime/mediaRuntime.
    hardware.graphics = {
      enable = true;
      enable32Bit = true;
    };

    environment.sessionVariables = {
      LIBVA_DRIVER_NAME = "iHD";
    };
  };
}
