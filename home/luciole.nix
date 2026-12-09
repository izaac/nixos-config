# Luciole palette derived from the Stylix base16 scheme, so the file manager
# matches the rest of the desktop. Luciole does not follow GTK colors, it reads
# this file from ~/.config/luciole/colors.toml.
{config, ...}: let
  c = config.lib.stylix.colors.withHashtag;
in {
  xdg.configFile."luciole/colors.toml".text = ''
    # Automatic
    [colors]
    primary = "${c.base0D}"
    on_primary = "${c.base00}"
    primary_container = "${c.base02}"
    on_primary_container = "${c.base05}"

    secondary = "${c.base0E}"
    on_secondary = "${c.base00}"
    secondary_container = "${c.base02}"
    on_secondary_container = "${c.base05}"

    tertiary = "${c.base0C}"
    on_tertiary = "${c.base00}"
    tertiary_container = "${c.base02}"
    on_tertiary_container = "${c.base05}"

    error = "${c.base08}"
    on_error = "${c.base00}"
    error_container = "${c.base08}"
    on_error_container = "${c.base00}"

    surface = "${c.base00}"
    surface_container_low = "${c.base01}"
    surface_container = "${c.base01}"
    surface_container_high = "${c.base02}"
    surface_container_highest = "${c.base02}"
    on_surface = "${c.base05}"
    on_surface_variant = "${c.base04}"

    outline_variant = "${c.base03}"
    hover = "${c.base02}"
    on_hover = "${c.base05}"
    shadow = "#000000"
    scrim = "#000000"

    # Dark
    [dark]
    primary = "${c.base0D}"
    on_primary = "${c.base00}"
    primary_container = "${c.base02}"
    on_primary_container = "${c.base05}"

    secondary = "${c.base0E}"
    on_secondary = "${c.base00}"
    secondary_container = "${c.base02}"
    on_secondary_container = "${c.base05}"

    tertiary = "${c.base0C}"
    on_tertiary = "${c.base00}"
    tertiary_container = "${c.base02}"
    on_tertiary_container = "${c.base05}"

    error = "${c.base08}"
    on_error = "${c.base00}"
    error_container = "${c.base08}"
    on_error_container = "${c.base00}"

    surface = "${c.base00}"
    surface_container_low = "${c.base01}"
    surface_container = "${c.base01}"
    surface_container_high = "${c.base02}"
    surface_container_highest = "${c.base02}"
    on_surface = "${c.base05}"
    on_surface_variant = "${c.base04}"

    outline_variant = "${c.base03}"
    hover = "${c.base02}"
    on_hover = "${c.base05}"
    shadow = "#000000"
    scrim = "#000000"

    # Light
    [light]
    primary = "${c.base0D}"
    on_primary = "${c.base07}"
    primary_container = "${c.base05}"
    on_primary_container = "${c.base00}"

    secondary = "${c.base0E}"
    on_secondary = "${c.base07}"
    secondary_container = "${c.base05}"
    on_secondary_container = "${c.base00}"

    tertiary = "${c.base0C}"
    on_tertiary = "${c.base07}"
    tertiary_container = "${c.base05}"
    on_tertiary_container = "${c.base00}"

    error = "${c.base08}"
    on_error = "${c.base07}"
    error_container = "${c.base08}"
    on_error_container = "${c.base00}"

    surface = "${c.base07}"
    surface_container_low = "${c.base06}"
    surface_container = "${c.base06}"
    surface_container_high = "${c.base05}"
    surface_container_highest = "${c.base05}"
    on_surface = "${c.base00}"
    on_surface_variant = "${c.base01}"

    outline_variant = "${c.base04}"
    hover = "${c.base05}"
    on_hover = "${c.base00}"
    shadow = "#000000"
    scrim = "#000000"
  '';
}
