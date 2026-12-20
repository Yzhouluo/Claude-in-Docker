#!/usr/bin/python3
"""Compile native Xfwm4 SVG geometry and GTK imports. No image conversion."""
from pathlib import Path
import os,sys

here=Path(__file__).resolve().parent
themes=Path("/usr/share/themes")
dest=themes
if sys.argv[1:]==["--fixture"] and Path("/tmp/cid-synthetic-only").is_file():
    dest=Path.home()/".themes"
elif len(sys.argv)>1 or os.getuid()!=0:
    raise SystemExit("Build step only")

def svg(name,w,h,body):
    text=f'<svg xmlns="http://www.w3.org/2000/svg" width="{w}" height="{h}" viewBox="0 0 {w} {h}">{body}</svg>\n'
    (folder/(name+".svg")).write_text(text)
def rect(w,h,color,x=0,y=0,r=0):
    return f'<rect x="{x}" y="{y}" width="{w}" height="{h}" rx="{r}" fill="{color}"/>'
def frame(name,dark):
    global folder
    folder=dest/name/"xfwm4"
    folder.mkdir(parents=True,exist_ok=True)
    bg,edge,fg,muted,hover,down=("#262d37","#414b59","#eef4ff","#aab6c6","#3e4c61","#50617a") if dark else (
        "#f7f9fc","#ccd6e2","#1a293b","#647387","#e1e9f4","#ccdaeb")
    (folder/"themerc").write_text(f"""active_text_color={fg}
inactive_text_color={muted}
title_vertical_offset_active=0
title_vertical_offset_inactive=0
title_shadow_active=false
title_shadow_inactive=false
title_horizontal_offset=4
full_width_title=true
button_offset=8
button_spacing=0
maximized_offset=0
frame_border_top=5
show_app_icon=true
shadow_delta_height=4
shadow_delta_width=-4
shadow_delta_x=-4
shadow_delta_y=-5
shadow_opacity=22
""")
    for state in ("active","inactive"):
        stripe=rect(8,56,bg)+rect(8,1,edge)+rect(8,1,edge,0,55)
        for i in range(1,6):svg(f"title-{i}-{state}",8,56,stripe)
        svg("bottom-"+state,8,5,rect(8,5,bg)+rect(8,1,edge,0,4))
        for side in ("left","right"):
            flip='translate(5,0) scale(-1,1)' if side=="right" else "translate(0,0)"
            edgebar=rect(5,6,bg)+rect(1,6,edge)
            svg(f"{side}-{state}",5,6,f'<g transform="{flip}">{edgebar}</g>')
            corner=f'<path d="M0,0H5V5Q0,5 0,0Z" fill="{edge}"/><path d="M1,0H5V4Q1,4 1,0Z" fill="{bg}"/>'
            svg(f"bottom-{side}-{state}",5,5,f'<g transform="{flip}">{corner}</g>')
            flip='translate(14,0) scale(-1,1)' if side=="right" else "translate(0,0)"
            corner=f'<path d="M0 56V14Q0 0 14 0V56Z" fill="{edge}"/><path d="M1 56V14Q1 1 14 1V55H5V56Z" fill="{bg}"/>'
            svg(f"top-{side}-{state}",14,56,f'<g transform="{flip}">{corner}</g>')
    marks={
        "menu":"",
        "close":"M20 20L36 36M36 20L20 36",
        "maximize":"M20 20H36V36H20Z",
        "maximize-toggled":"M19 23H33V37H19ZM23 23V19H37V33H33",
        "hide":"M19 33H37",
        "shade":"M19 32L28 23L37 32",
        "shade-toggled":"M19 24L28 33L37 24",
        "stick":"M24 20H32L31 26L36 30H20L25 26ZM28 30V37",
        "stick-toggled":"M19 19L37 37M23 19H33L32 25L37 30H32M26 30H19L22 26M28 33V37",
    }
    for action,shape in marks.items():
        for state in ("active","inactive","prelight","pressed"):
            color=muted if state=="inactive" else fg
            content=rect(56,56,bg)+rect(56,1,edge)+rect(56,1,edge,0,55)
            if state in ("prelight","pressed"):
                fill=hover if state=="prelight" else down
                if action=="close":
                    color="#ffffff"
                    fill="#d74748" if state=="prelight" else "#ac3034"
                content+=rect(44,42,fill,6,7,11)
            if shape:
                content+=f'<path d="{shape}" fill="none" stroke="{color}" stroke-width="2.5" stroke-linecap="round" stroke-linejoin="round"/>'
            svg(f"{action}-{state}",56,56,content)
def gtk(name,variant,dark):
    base=themes/variant
    sub=dest/name/"gtk-3.0"
    sub.mkdir(exist_ok=True,parents=True)
    for other in ("gtk-2.0","gtk-4.0"):
        link=sub.parent/other
        if not link.exists():link.symlink_to(base/other,target_is_directory=True)
    for file in ("gtk.css","gtk-dark.css"):
        source=base/"gtk-3.0"/file
        if not source.is_file():raise RuntimeError("Orchis GTK 3 styles required")
        css=f'@import url("{source.as_uri()}");\n'+(here/"shell.css").read_text()
        (sub/file).write_text(css)
    label='Papirus-Dark' if dark else 'Papirus'
    (sub.parent/"index.theme").write_text(f"""[Desktop Entry]
Type=X-GNOME-Metatheme
Name={name}
[X-GNOME-Metatheme]
GtkTheme={name}
IconTheme={label}
MetacityTheme={variant}
CursorTheme=Adwaita
""")
for dark in (False,True):
    name="CǐD-Dark" if dark else "CǐD-Light"
    frame(name,dark)
    gtk(name,"Orchis-Dark" if dark else "Orchis-Light",dark)
