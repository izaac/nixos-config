{lib, ...}: {
  # Hardware-specific performance profile for ninja
  systemd = {
    tmpfiles.rules = [
      "w /sys/bus/platform/drivers/amd_x3d_vcache/AMDI0101:00/amd_x3d_mode - - - - cache"
      "w /sys/devices/system/cpu/cpu*/cpufreq/energy_performance_preference - - - - balance_performance"
      # Summer-friendly: cap boost at 4.5 GHz (4500000 KHz), GameMode unlocks full 5.7 GHz
      "w /sys/devices/system/cpu/cpu*/cpufreq/scaling_max_freq - - - - 4500000"
    ];

    targets = {
      sleep.enable = false;
      suspend.enable = false;
      hibernate.enable = false;
      hybrid-sleep.enable = false;
    };

    sleep.settings.Sleep = {
      AllowSuspend = "no";
      AllowHibernation = "no";
      AllowSuspendThenHibernate = "no";
      AllowHybridSleep = "no";
    };

    oomd.enable = true;

    # Resource caps merge with the nixpkgs-managed unit instead of mkForce
    # wiping it (scheduling policies have first-class nix.* options below).
    services.nix-daemon.serviceConfig = {
      CPUWeight = 1;
      IOWeight = 1;
      MemoryMax = "40G";
      MemoryHigh = "36G";
      AllowedCPUs = "8-15,24-31";
      OOMScoreAdjust = 1000;
    };
  };

  nix = {
    daemonCPUSchedPolicy = "idle";
    daemonIOSchedClass = "idle";
  };

  boot = {
    # Universal hardening + dirty-page tuning live in modules/core/performance.nix.
    # Keys here are workstation-specific (high-core scheduling, big NIC buffers,
    # debug-friendly dmesg) and override mkDefault values from the shared module.

    # Disable USB autosuspend to eliminate tiny wake-up delays for mice and
    # keyboards. Desktop-only: it holds every USB device at full power, so
    # laptops leave the kernel default in place.
    kernelParams = ["usbcore.autosuspend=-1"];

    kernel.sysctl = {
      "kernel.dmesg_restrict" = 0; # Workstation: allow non-root dmesg for debugging
      "kernel.split_lock_mitigate" = 0; # Performance trade-off on this 16-core CPU

      "net.core.wmem_max" = 67108864;
      "net.core.rmem_max" = 67108864;
      "net.core.optmem_max" = 65536;
      "net.ipv4.tcp_fastopen" = 3;
      "net.ipv4.tcp_slow_start_after_idle" = 0;
      "net.ipv4.tcp_tw_reuse" = 1;
      "net.core.netdev_max_backlog" = 5000;
      "net.core.netdev_budget" = 300;
      # The kernel rejects values below 2 * USEC_PER_SEC / HZ
      # (net/core/sysctl_net_core.c). With HZ=250 that minimum is 8000;
      # 4000 only works on HZ=1000 builds, so keep the portable minimum.
      "net.core.netdev_budget_usecs" = 8000;
      "net.ipv4.tcp_max_syn_backlog" = 8192;
    };
  };

  services = {
    # scx_lavd is configured in gaming/default.nix (services.scx-loader)

    logind.settings.Login = {
      HandleSuspendKey = "ignore";
      HandleHibernateKey = "ignore";
      HandleLidSwitch = "ignore";
      NAutoVTs = 0; # Don't autospawn gettys — greetd handles login
    };

    fwupd.enable = false;
    acpid.enable = lib.mkForce false;
  };

  # Rescue console. NAutoVTs = 0 means no getty is autospawned, so the niri
  # session on tty1 is the only login by default. Keep one always-live getty
  # on tty2 as a local fallback if the graphical session wedges (for example
  # while testing DPMS blanking). Reach it with Ctrl+Alt+F2; SSH and tailscale
  # remain the primary remote rescue path.
  systemd.services."getty@tty2" = {
    enable = true;
    wantedBy = ["multi-user.target"];
  };

  nix.settings = {
    max-jobs = 6;
    cores = 8;
  };
}
