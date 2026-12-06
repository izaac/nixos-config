# plex: Intel N100 Mini PC (Headless Plex media server + home server).
{
  config,
  lib,
  pkgs,
  inputs,
  userConfig,
  siteConfig,
  ...
}: let
  # Transcode scratch, deliberately on disk rather than under /tmp. See the
  # plex-preferences service below for why.
  transcodeDir = "${config.services.plex.dataDir}/Transcode";

  # Plex's butler maintenance window, 24h clock. Matches Plex's own default of
  # 02:00 to 05:00: the box is idle then, and the overnight load has been cut
  # substantially by the analysis settings below. Pinned explicitly rather than
  # left to Plex's default so the window is visible and version controlled.
  butlerStartHour = 2;
  butlerEndHour = 5;

  # Analysis tasks, all of which read file *content* over the network mount and
  # so are far more expensive here than on a local disk. Values are Plex's
  # "behavior" enum: never | scheduled | asap.
  #
  # `never` for the four that are not worth their cost here. There is no music
  # library (loudness, sonic) and no DVR tuner (ad markers). Preview thumbnails
  # are also off, which is Plex's own default; they read every file end to end
  # and store the images in the database, and Plex's docs warn against enabling
  # them on a large existing library for exactly this reason.
  #
  # Credits and intro detection are off for the same reason, learned the hard
  # way. Both decode the whole film, so on this library that is a second full
  # download of a file that was just downloaded, and they do not respect
  # `scheduled` when something asks for an analysis directly: replacing a file
  # and telling Plex to re-read it spawned a credits pass immediately, at over
  # 100% CPU and 9 MB/s, competing with the job that had just written the file.
  # Skip Intro and Skip Credits are not worth that on a cloud mount.
  #
  # `scheduled` for chapter thumbnails, which stay cheap because they sample
  # frames rather than decoding the whole file.
  analysisBehavior = {
    GenerateBIFBehavior = "never";
    LoudnessAnalysisBehavior = "never";
    MusicAnalysisBehavior = "never";
    GenerateAdMarkerBehavior = "never";
    GenerateCreditsMarkerBehavior = "never";
    GenerateIntroMarkerBehavior = "never";
    GenerateChapterThumbBehavior = "scheduled";
  };

  # Transcoding. This host almost only serves the LAN. The library is entirely
  # 1080p or lower (sampled 120 items: nothing above 1920 wide) and QuickSync
  # encodes 1080p h264 at roughly 6x realtime here, so a playback transcode is
  # a bounded, on-demand load rather than a threat.
  #
  # Video transcoding is deliberately allowed. It was disabled for a while on
  # the assumption that transcodes were implicated in the overnight hangs, but
  # those turned out to be unattended butler analysis walking the whole library
  # for hours, which is a different shape of load entirely and is now off.
  #
  # The practical reason to allow it is subtitles. Plex has no "transcode only
  # for subtitles" option, and burning in a subtitle requires a full video
  # transcode. The library carries `ass` and `pgs` (bitmap) tracks that many
  # clients cannot render; with transcoding refused those subtitles simply
  # never appear.
  #
  # TranscoderVideoResolutionLimit caps output at 1080p. Nothing in the library
  # exceeds that today, so it changes nothing now and prevents a future 4K file
  # from starting a transcode this box cannot sustain.
  #
  # TranscoderQuality stays at Plex's default of 0 (automatic). LAN bitrate
  # limits are deliberately left unset, since a quality cap is a common way to
  # force transcodes on otherwise direct-playable files.
  transcoderSettings = {
    TranscoderCanOnlyRemuxVideo = "0";
    TranscoderVideoResolutionLimit = "1920x1080";
    TranscoderQuality = "0";

    # Tone mapping now actually applies, since it is the transcoder that does
    # it: HDR sources will not look washed out on an SDR client.
    TranscoderToneMapping = "1";

    # QuickSync does the work instead of the CPU. Without these the same
    # transcode would be software and would not keep up.
    HardwareAcceleratedCodecs = "1";
    HardwareAcceleratedEncoders = "1";
  };

  # Individual butler tasks, on ("1") or off ("0"). These are the Scheduled
  # Tasks checkboxes in the UI, separate from the analysis behaviours above.
  #
  # The three disabled ones each walk the whole library reading file content
  # over the network. DeepMediaAnalysis is the task that was running during the
  # 2026-09-06 13:39 hang, working through a backlog thousands of items deep.
  # UpgradeMediaAnalysis repeats that whole pass whenever Plex bumps its
  # analysis version, and EPG guide refresh does nothing without a tuner.
  #
  # Everything left enabled is local and cheap: database backup and optimise,
  # bundle and cache cleanup, blob garbage collection, and metadata refresh.
  # RefreshLibraries stays off, which is also Plex's default; scanning is
  # driven by ScheduledLibraryUpdateInterval instead.
  butlerTasks = {
    ButlerTaskDeepMediaAnalysis = "0";
    ButlerTaskUpgradeMediaAnalysis = "0";
    ButlerTaskRefreshEpgGuides = "0";

    ButlerTaskBackupDatabase = "1";
    ButlerTaskOptimizeDatabase = "1";
    ButlerTaskCleanOldBundles = "1";
    ButlerTaskCleanOldCacheFiles = "1";
    ButlerTaskGarbageCollectBlobs = "1";
    ButlerTaskRefreshLocalMedia = "1";
    ButlerTaskRefreshPeriodicMetadata = "1";
    ButlerTaskRefreshLibraries = "0";
  };

  # Seconds between library scans. Plex cannot get change notifications from a
  # network mount, so periodic scanning is how new media is discovered. Hourly
  # was re-queueing analysis work far more often than the library actually
  # changes; 6h still finds new files the same day.
  scheduledLibraryUpdateInterval = 6 * 60 * 60;
in {
  imports = [
    ../workstation-common.nix
    ../../modules/profiles/server.nix
    ./disko.nix
    ./ssh.nix
    ./media-stack.nix
    ./guards.nix
    inputs.nixos-hardware.nixosModules.common-cpu-intel
    inputs.nixos-hardware.nixosModules.common-pc-ssd
  ];

  networking = {
    hostName = "plex";
    wireless.enable = false;
    nftables.enable = true;

    # Static resolvers. DNS on this host is otherwise whatever dhcpcd last heard
    # from the router: when the IPv6 router advertisement expired on 2026-11-02,
    # resolvconf rewrote /etc/resolv.conf empty, every lookup (including the
    # ul-crypt rclone backend) failed, and reads through the mount EIO'd until
    # the RA came back. Static entries are submitted through resolvconf as
    # "nixos-dns" and survive dhcpcd add/remove churn. Pi-hole first,
    # 1.1.1.1 as fallback if it is down.
    nameservers = ["192.168.0.96" "1.1.1.1"];

    # dhcpcd's resolv.conf hook rewrote the file from router advertisements
    # only, so when the IPv6 RA expired on 2026-11-02 it installed an empty
    # /etc/resolv.conf and every lookup on the host failed. With that hook off,
    # resolvconf owns the file and the static nameservers above are the only
    # source, so RA churn can never flush DNS again. The interface still gets
    # its address and routes from dhcpcd; only the resolver hook is dropped.
    dhcpcd.extraConfig = "nohook resolv.conf";

    firewall.extraInputRules = ''
      # CVE-2026-98432: drop IPv4 TCP packets with IP options (hdrlength > 5 words = > 20 bytes)
      ip protocol tcp ip hdrlength > 5 drop
    '';
  };

  # Passwordless sudo matching ninja
  security.sudo-rs.wheelNeedsPassword = false;

  # Lock the local password. Access is ssh key only and sudo is passwordless,
  # so no console login path remains. Applied on every switch, overriding the
  # password set by hand during installation (users.mutableUsers stays on).
  users.users.${userConfig.username}.hashedPassword = "!";

  # Blacklist the RTL8822CE WiFi driver to keep a pure wired headless setup
  boot.blacklistedKernelModules = ["rtw88_8822ce"];

  # Recurring hangs, seven so far, under load and at idle. Nothing reaches the
  # journal, but the kernel dumps to EFI pstore and systemd-pstore archives it
  # to /var/lib/systemd/pstore. Those dumps show control-flow corruption in a
  # different kernel function every time, which points at the hardware; the RAM
  # is non-ECC so nothing else would catch it. See docs/plex.md.
  #
  # mem_profiling: the first hang oopsed in the allocation profiling
  # instrumentation, a debugging aid with no use here.
  #
  # intel_idle.max_cstate=4 blocks C10 and keeps the rest. Do not lower it: on
  # this CPU max_cstate=1 leaves no usable state at all ("max_cstate 1 reached",
  # POLL the only entry in sysfs), and busy-looping raised the idle package
  # temperature from 50 to 70 C. Heat shortens DRAM retention, so that trade
  # works against the actual fault. The index counts the driver's own table
  # (C1, C1E, C6, C8, C10 on Gracemont), so recheck after a kernel upgrade:
  #
  #   grep . /sys/devices/system/cpu/cpu0/cpuidle/state*/name
  boot.kernelParams = [
    "sysctl.vm.mem_profiling=0"
    "intel_idle.max_cstate=4"
    "i915.enable_guc=3"
  ];

  # These four overrides existed to survive 8G. On 16G the box idles at 1.3G
  # used with zero memory pressure, so they are no longer about capacity. Two
  # of them are still right for other reasons, noted at each; the zram split
  # and the swapfile are kept as cheap conservative defaults for a server.
  zramSwap.memoryPercent = 50;

  swapDevices = [
    {
      device = "/var/swapfile";
      size = 8192; # MiB
    }
  ];

  # Recovery. The sysctls cover a kernel alive enough to panic; the default of
  # 0 halts forever, which cost 6.5h and 3.4h.
  boot.kernel.sysctl = {
    "kernel.panic" = 30;
    "kernel.panic_on_oops" = 1;
    "kernel.hardlockup_panic" = 1;

    # The shared 180 is desktop tuning that assumes swap is zram and therefore
    # fast. This host also has a swapfile on the same SATA SSD that serves
    # media, so evicting anonymous pages there costs playback latency.
    "vm.swappiness" = 60;

    # Percentages of RAM, so more RAM means a bigger writeback burst, not a
    # smaller one: the shared 10/5 is 1.6G/800M of dirty pages on 16G, flushed
    # through the one SATA SSD that rclone is already writing its cache to.
    # This is about the disk, not the memory, and did not stop mattering when
    # the DIMM was replaced.
    "vm.dirty_ratio" = 5;
    "vm.dirty_background_ratio" = 2;
  };

  # /dev/watchdog is intel_oc_wdt. systemd pings at half the interval, so 60s
  # tolerates a 30s stall before the board resets itself.
  systemd.settings.Manager.RuntimeWatchdogSec = "60s";

  # Firmware for Intel N100 iGPU (GuC/HuC/DMC) and CPU microcode
  hardware.enableRedistributableFirmware = true;

  # Hardware acceleration for Intel N100 QuickSync transcoding
  hardware.graphics = {
    enable = true;
    extraPackages = with pkgs; [
      intel-media-driver
      intel-vaapi-driver
      intel-compute-runtime
      vpl-gpu-rt
    ];
  };

  environment.sessionVariables = {
    LIBVA_DRIVER_NAME = "iHD";
  };

  systemd.services.plex.environment = {
    LIBVA_DRIVER_NAME = "iHD";
  };

  # Headless server overrides
  mySystem.core.tailscale = {
    enable = true;
    # Always-on wired box, so it carries the tailnet's LAN subnet route.
    # Exit-node duty sits on gl-mt3000, so this host does not offer itself.
    advertiseRoutes = [siteConfig.subnet];
    advertiseExitNode = false;
    routingInterface = "enp1s0";
    # Local LAN Pi-hole (192.168.0.96) handles DNS via DHCP, so keep
    # MagicDNS off to match the ninja default.
    acceptDns = false;
  };

  # Enable Plex Media Server
  #
  # Pinned to izaac/nix-packages, which tracks the newest build on plex.tv.
  # nixpkgs trails upstream by weeks, and this box is internet-facing through
  # plex.tv relay, so server-side security fixes should not wait on a channel
  # bump. Drop the override once nixpkgs catches up and stays current.
  services.plex = {
    enable = true;
    openFirewall = true;
    user = userConfig.username;
    package = inputs.nix-packages.packages.${pkgs.stdenv.hostPlatform.system}.plex;
  };

  # No global IPv6 route here (ULA and tailscale only), so Plex's AAAA lookups
  # for pubsub*.plex.bz fail with "Network unreachable" before falling back to
  # IPv4. Prefer IPv4 in getaddrinfo; IPv6 stays up for tailscale0.
  environment.etc."gai.conf".text = ''
    precedence ::ffff:0:0/96  100
  '';

  # Disk management daemon
  services.udisks2.enable = true;

  # Allow wheel users to manage disks with udisks2 without password prompts (needed for headless/SSH)
  security.polkit.extraConfig = ''
    polkit.addRule(function(action, subject) {
      if (action.id.indexOf("org.freedesktop.udisks2.") === 0 && subject.isInGroup("wheel")) {
        return polkit.Result.YES;
      }
    });
  '';

  # Fuse support for rclone mounts.
  #
  # `enable` is explicit because the nixpkgs 26.11 bump flipped the
  # `programs.fuse.enable` default from true to false. Without it the module
  # no longer writes /etc/fuse.conf (so `user_allow_other` is absent) and no
  # longer creates the fusermount3 setuid wrapper, which broke the rclone
  # --allow-other mount run as a non-root user. See docs/plex.md.
  programs.fuse = {
    enable = true;
    userAllowOther = true;
  };

  # Transcode scratch directory.
  #
  # /srv/media itself and the mergerfs staging tree are created by
  # media-stack.nix, which owns that layout. Only the transcode scratch is left
  # here, since it is a Plex detail rather than a media-stack one.
  systemd.tmpfiles.rules = [
    "d ${transcodeDir} 0755 ${config.services.plex.user} ${config.services.plex.group} -"
  ];

  # Plex settings live in a Preferences.xml that Plex itself rewrites (tokens,
  # machine identifier, anything changed in the UI), so the file cannot be a
  # store symlink. Instead, stamp only the keys that must not drift, before
  # each start. Everything else is left to Plex.
  #
  # TranscoderTempDirectory is the important one. It defaulted to
  # /tmp/plex-transcode, and because the unit runs with PrivateTmp=true that was
  # a systemd-provided tmpfs, i.e. RAM, on a host with 8G of it. Pointing it at
  # the data directory puts transcode scratch on disk instead. See docs/plex.md.
  #
  # The old value also carried a trailing space, which is why it reads oddly in
  # any dump of the file.
  systemd.services.plex-preferences = {
    description = "Stamp declarative settings into Plex Preferences.xml";
    before = ["plex.service"];
    requiredBy = ["plex.service"];
    serviceConfig = {
      Type = "oneshot";
      User = config.services.plex.user;
      Group = config.services.plex.group;
    };
    script = let
      prefs = "${config.services.plex.dataDir}/Plex Media Server/Preferences.xml";
    in ''
      # First run: Plex has not created the file yet, so there is nothing to
      # stamp. Plex writes its own defaults and the next start will fix them up.
      if [ ! -f "${prefs}" ]; then
        echo "Preferences.xml not present yet, skipping"
        exit 0
      fi

      set_pref() {
        ${lib.getExe pkgs.xmlstarlet} edit --inplace \
          --insert "/Preferences[not(@$1)]" --type attr --name "$1" --value "$2" \
          --update "/Preferences/@$1" --value "$2" \
          "${prefs}"
      }

      # Transcode scratch on disk, not the PrivateTmp tmpfs.
      set_pref TranscoderTempDirectory "${transcodeDir}"

      # Butler maintenance window. Plex falls back to 02:00-05:00 when these
      # keys are absent; pinned so the window is explicit rather than implied.
      set_pref ButlerStartHour "${builtins.toString butlerStartHour}"
      set_pref ButlerEndHour "${builtins.toString butlerEndHour}"

      # Library scan interval, in seconds.
      set_pref ScheduledLibraryUpdateInterval "${builtins.toString scheduledLibraryUpdateInterval}"

      # Analysis behaviours: keep the expensive ones off or deferred.
      ${lib.concatStringsSep "\n" (
        lib.mapAttrsToList (k: v: ''set_pref ${k} "${v}"'') analysisBehavior
      )}

      # Individual butler tasks.
      ${lib.concatStringsSep "\n" (
        lib.mapAttrsToList (k: v: ''set_pref ${k} "${v}"'') butlerTasks
      )}

      # Transcoding: never touch the video stream.
      ${lib.concatStringsSep "\n" (
        lib.mapAttrsToList (k: v: ''set_pref ${k} "${v}"'') transcoderSettings
      )}
    '';
  };

  # Systemd service to auto-mount rclone ul-crypt drive on boot
  #
  # This mount is one branch of the mergerfs union, not the library root.
  # media-stack.nix mounts /var/lib/media-staging/local and /srv/media-remote
  # together at /srv/media, orders itself after this unit, and Plex in turn
  # waits for that union. Nothing should write through this path directly.
  systemd.services.rclone-ul-crypt = {
    description = "Rclone mount for ul-crypt media drive";
    after = ["network-online.target"];
    wants = ["network-online.target"];
    wantedBy = ["multi-user.target"];
    path = [
      "/run/wrappers"
      pkgs.fuse3
      pkgs.rclone
    ];
    serviceConfig = {
      Type = "notify";
      ExecStart = let
        flags = [
          "--config /home/${userConfig.username}/.config/rclone/rclone.conf"
          "--allow-other"

          # Content cache. Capped at 20G to leave room on the 233G root; entries
          # expire after 12h, and rclone auto-purges when root free space drops below 45G.
          "--vfs-cache-mode full"
          "--vfs-cache-max-size 20G"
          "--vfs-cache-max-age 12h"
          "--vfs-cache-min-free-space 45G"
          "--vfs-cache-poll-interval 1m"

          # Directory listings. The default is 5 minutes, which meant rclone
          # re-fetched the movies listing (6300+ entries) from the provider over the
          # network every 5 minutes, and continuously during a library scan.
          # Matches the 72h used for the Google Drive mount in home/rclone.nix.
          #
          # The backend reports ChangeNotify=false, so --poll-interval cannot
          # pick up changes made outside the mount. Nothing writes through
          # /srv/media-remote directly: media-stack.nix mounts this tree as the
          # second branch of the mergerfs union at /srv/media, and its mover
          # uploads from the local branch with `rclone move ... ul-crypt:`.
          # Those uploads are invisible to this cache, so the mover follows each
          # one with `rclone rc vfs/refresh recursive=true`. See docs/plex.md.
          "--dir-cache-time 72h"

          # FUSE attribute cache, default 1s. Plex stats every file it scans,
          # and each miss is a round trip. Matched to dir-cache-time: the
          # backend cannot report attribute changes either, so a stale attr is
          # the same trade the directory cache already makes, refreshed the
          # same way (writes through the mount, or `rclone rc vfs/refresh`).
          "--attr-timeout 72h"

          # Sequential streaming: 32M chunks reduce round trips, 64M read-ahead
          # bounds SSD cache write amplification in full mode, and chunk limit is 1G.
          "--buffer-size 64M"
          "--vfs-read-chunk-size 32M"
          "--vfs-read-ahead 64M"
          "--vfs-read-chunk-size-limit 1G"

          # Loopback-only control socket, so vfs/refresh can be triggered after
          # an out-of-band upload. Not reachable off the box; the firewall does
          # not open this port either.
          "--rc"
          "--rc-addr 127.0.0.1:5572"
          "--rc-no-auth"
        ];
      in "${pkgs.rclone}/bin/rclone mount ul-crypt: /srv/media-remote ${lib.concatStringsSep " " flags}";
      # DNS is not ready the moment the network comes up. Without this gate the
      # mount fails resolution on boot and rclone exits before the resolver is
      # usable.
      ExecStartPre = pkgs.writeShellScript "wait-for-rclone-dns" ''
        for i in {1..30}; do
          if ${pkgs.glibc.getent}/bin/getent hosts apis.uloz.to >/dev/null 2>&1; then
            exit 0
          fi
          ${pkgs.coreutils}/bin/sleep 1
        done
        echo "Timed out waiting for DNS resolution of apis.uloz.to" >&2
        exit 1
      '';
      ExecStop = "/run/current-system/sw/bin/umount -l /srv/media-remote";
      Restart = "on-failure";
      RestartSec = "10s";
      User = userConfig.username;
      Group = "users";
    };
  };

  environment.systemPackages = with pkgs; [
    ffmpeg-headless
    htop
    intel-gpu-tools
  ];
}
