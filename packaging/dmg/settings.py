# dmgbuild settings: what is in the disk image and where. The places match render-background.swift.
# Needs -D folder=<holding Brol.app and Licences> and -D background=<image>.
import os

folder = defines["folder"]
background = defines["background"]
files = [os.path.join(folder, "Brol.app"), os.path.join(folder, "Licences")]
# No Applications folder to drag onto: Brol installs itself when opened (AppInstaller.swift).
icon = os.path.join(folder, "Brol.app/Contents/Resources/BrolIcon.icns")
# No hide_extensions: it marks the app in a way that breaks its signature (codesign --strict).

format = "UDZO"
filesystem = "HFS+"

# 68 points taller than the image: 500 points of it show under the title and tab bars.
window_rect = ((200, 120), (660, 568))
default_view = "icon-view"
show_status_bar = show_tab_view = show_toolbar = show_pathbar = show_sidebar = False
icon_size = 112
text_size = 13
arrange_by = None
icon_locations = {"Brol.app": (330, 196), "Licences": (330, 390)}
