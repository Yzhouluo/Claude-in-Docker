"""Native application and upgrade checks. Only run in the disposable UX lab."""
import os, re, runpy, subprocess as sp, tempfile, time
from pathlib import Path

home=Path.home()
state=home/'.config/cid'
if not Path("/tmp/cid-synthetic-only").is_file() or home!=Path('/home/cid'):
    raise SystemExit("Synthetic desktop required")
def call(*args):
    return sp.check_output(args,timeout=20,text=True).strip()
def get(c,p):return call("xfconf-query","-c",c,"-p",p)
def change(c,p,v):call("xfconf-query","-c",c,"-p",p,"-s",v)
def wait_for(predicate,label):
    for _ in range(70):
        if predicate():return
        time.sleep(.15)
    raise RuntimeError(label)
def check_ui():
    assert call("id","-un")=="cid" and call("id","-gn")=="cid"
    assert call("xdg-user-dir","DESKTOP")=="/home/cid/Desktop"
    assert call("xdg-settings","get","default-web-browser")=="google-chrome.desktop"
    for f in (home/"Desktop").glob("*.desktop"):
        assert os.access(f,os.X_OK)
        assert call("sha256sum",f).split()[0] in call("gio","info","-a","metadata::xfce-exe-checksum",f)
    assert len(list((home/"Desktop").glob("*.desktop")))==5
    data=(home/".config/xfce4/desktop/icons.screen0.yaml").read_text()
    assert '/home/desktop' not in data
    cells=re.findall(r'row: (\d+)\n      col: (\d+)',data)
    assert len(cells)==8 and len(set(cells))==8 and set(cells)=={(str(i),str(j)) for i in range(4) for j in range(2)}
    assert (home/".config/gtk-3.0/bookmarks").read_text().count("file:///workspace")==2
    print("PASS account, two-column icon grid, bookmarks and default browser")
    key="/backdrop/screen0/monitorscreen/workspace0/last-image"
    for mode,name,dpi in [("dark","moon.png","192"),("stock","xfce-cp-dark.svg","192"),("standard","xfce-cp-dark.svg","168"),("light","lake.png","168"),("larger","lake.png","192")]:
        call("cid-display",mode)
        assert get("xfce4-desktop",key).endswith("/"+name)
        assert get("xsettings","/Xft/DPI")==dpi
        assert get("xfce4-desktop",key.replace("last-image","image-style"))=="5"
        result=call("cid-quick","--check")
        assert "Missing icons []" in result
        print("PASS",mode,name,dpi,result.splitlines()[0])
    change("xfce4-panel","/plugins/plugin-18/base-directory","/home/desktop")
    call("cid-display","auto")
    assert get("xfce4-panel","/plugins/plugin-18/base-directory")==str(home)
    custom="/usr/share/backgrounds/xfce/xfce-flower.svg"
    change("xfce4-desktop",key,custom)
    change("xfce4-terminal","/color-foreground","#baaabb")
    change("thunar","/last-icon-view-zoom-level","THUNAR_ZOOM_LEVEL_75_PERCENT")
    (state/"appearance-v2").unlink()
    (state/"appearance-v3").unlink()
    call("cid-display","auto")
    assert get("xfce4-desktop",key)==custom and get("xfce4-terminal","/color-foreground")=="#baaabb"
    assert get("thunar","/last-icon-view-zoom-level")=="THUNAR_ZOOM_LEVEL_75_PERCENT"
    print("PASS custom wallpaper, colour, zoom preserved and old panel path repaired")
    call("cid-display","restore")
    assert get("xsettings","/Xft/DPI")=="168"
    call("cid-display","light")
    call("cid-display","larger")
    (state/"appearance-v2").unlink()
    (state/"appearance-v3").unlink()
    call("cid-display","auto")
    assert get("thunar","/shortcuts-icon-size")=="THUNAR_ICON_SIZE_32"
    assert get("xfce4-terminal","/color-background")=="#12212f"
    assert get("xfce4-terminal","/scrolling-lines")=="10000"
    assert get("thunar","/last-icon-view-zoom-level")=="THUNAR_ZOOM_LEVEL_150_PERCENT"
    print("PASS restore and reapply native Xfce preferences")
def check_previous_release():
    # Recreate v2's settings and the exact known, unmodified Code shortcut.
    assert (state/"appearance-v2").exists()
    for channel,key,old_value in (
        ("xsettings","/Net/ThemeName","Greybird"),
        ("xfwm4","/general/theme","Greybird"),
        ("xfwm4","/general/title_font","Sans Bold 10"),
        ("xfce4-panel","/panels/panel-1/size","52"),
        ("xfce4-panel","/panels/panel-2/size","64"),
        ("thunar","/last-separator-position","170"),
        ("thunar","/last-window-width","1087"),
        ("thunar","/last-window-height","480"),
    ):
        change(channel,key,old_value)
    for p in ("background-rgba","background-style"):
        call("xfconf-query","-c","xfce4-panel","-p","/panels/panel-1/"+p,"-r")
    custom="/usr/share/backgrounds/xfce/xfce-flower.svg"
    bg="/backdrop/screen0/monitorscreen/workspace0/last-image"
    change("xfce4-desktop",bg,custom)
    shortcut=home/"Desktop/cid-claude-code.desktop"
    old="""[Desktop Entry]
Version=1.0
Name=Claude Code
Comment=Run Claude Code in the persistent workspace
Exec=/usr/local/bin/cid-code
Icon=utilities-terminal
Terminal=false
Type=Application
Categories=Development;ConsoleOnly;
"""
    shortcut.write_text(old)
    assert call("sha256sum",shortcut).startswith("2b7e896a1d6022e6a1891075da91bd2bf5b39e2e9b3faea71f548344b27dd825")
    (state/"appearance-v3").unlink()
    (state/"shortcuts-v3").unlink()
    call("cid-session-setup")
    call("cid-display","auto")
    assert "Icon=cid-code\n" in shortcut.read_text()
    assert call("sha256sum",shortcut).split()[0] in call("gio","info","-a","metadata::xfce-exe-checksum",shortcut)
    assert get("xfce4-desktop",bg)==custom
    for channel,key,expected in (
        ("xsettings","/Net/ThemeName","CǐD-Light"),
        ("xfwm4","/general/theme","CǐD-Light"),
        ("xfwm4","/general/title_font","Noto Sans SemiBold 9"),
        ("xfce4-panel","/panels/panel-1/size","56"),
        ("xfce4-panel","/panels/panel-2/size","70"),
        ("xfce4-panel","/panels/panel-1/background-style","1"),
        ("thunar","/last-separator-position","276"),
        ("thunar","/last-window-width","1087"),
        ("thunar","/last-window-height","734"),
    ):
        actual=get(channel,key)
        assert actual==expected,(channel,key,actual,expected)
    change("thunar","/last-window-width","1140")
    call("cid-display","light")
    print("PASS upgrade from Greybird v2, preserve custom wallpaper/window width, refresh trusted Code launcher")
def check_custom():
    impl=runpy.run_path("/usr/local/bin/cid-session-setup")
    with tempfile.TemporaryDirectory(dir=home) as d:
        user=Path(d)
        setup=user/".config/cid"
        setup.mkdir(parents=True)
        impl["atomic"].__globals__.update(HOME=user,STATE=setup)
        desk=user/"Desktop"
        desk.mkdir()
        changed=desk/"cid-quick.desktop"
        changed.write_text("My shortcut\n")
        changed.chmod(0o755)
        item=desk/"cid-transfer.desktop"
        item.symlink_to(changed)
        assert impl["launchers"](desk,False)
        assert changed.read_text()=="My shortcut\n" and item.is_symlink()
        assert not (desk/"google-chrome.desktop").exists()
        links=user/".config/gtk-3.0/bookmarks"
        links.parent.mkdir()
        links.write_text("file:///workspace/ Mine\nfile:///opt My tools")
        impl["bookmarks"]()
        impl["bookmarks"]()
        assert links.read_text()=="file:///workspace/ Mine\nfile:///opt My tools\nfile:///workspace/Transfer 文件交换\n"
        icons=user/".config/xfce4/desktop/icons.screen0.yaml"
        icons.parent.mkdir(parents=True)
        icons.write_text('configs:\n- level: 0\n  monitors:\n  - id: "x"\n  icons:\n    "/home/desktop/Desktop/test":\n      row: 2\n      col: 1\n    "'+str(user)+'/Desktop/test":\n      row: 3\n      col: 2\n    "/test":\n      row: 4\n      col: 6\n')
        impl["layout"](desk,False)
        body=icons.read_text()
        assert "/home/desktop" not in body and body.count("/Desktop/test")==1
        assert 'row: 3\n      col: 2' in body and 'row: 4\n      col: 6' in body
        print("PASS custom launcher, deleted launcher, symbolic link, bookmarks and custom icon geometry preserved")
def check_programs():
    with tempfile.TemporaryDirectory(prefix="cid-ux-") as tmp:
        result=Path(tmp)/"terminal"
        cmd=f'pwd >{result}; claude --version >>{result}'
        sp.run(["xfce4-terminal","--disable-server","--working-directory=/workspace","--execute","/bin/sh","-c",cmd],check=True,timeout=18)
        wait_for(lambda: result.is_file() and "Claude Code" in result.read_text(),"Terminal or CLI")
        assert result.read_text().splitlines()[0]=="/workspace"
        print("PASS real terminal and Claude Code",result.read_text().splitlines()[1])
    call("cid-transfer")
    wait_for(lambda: any("Thunar" in l and "Transfer" in l for l in call("wmctrl","-l").splitlines()),"Thunar transfer")
    print("PASS real Thunar transfer window")
    for row in call("wmctrl","-l").splitlines():
        if "Thunar" in row and "Transfer" in row:
            call("wmctrl","-i","-c",row.split()[0])
check_ui()
check_previous_release()
check_custom()
check_programs()
