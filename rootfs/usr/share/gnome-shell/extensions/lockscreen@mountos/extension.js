import Gio from 'gi://Gio';
import St from 'gi://St';
import {Extension, InjectionManager} from 'resource:///org/gnome/shell/extensions/extension.js';
import {UnlockDialog} from 'resource:///org/gnome/shell/ui/unlockDialog.js';

const PICTURES = 'file:///usr/share/mountos';

export default class extends Extension {
    enable() {
        this._injections = new InjectionManager();
        this._injections.overrideMethod(UnlockDialog.prototype, '_updateBackgroundEffects',
            () => function () {
                for (const widget of this._backgroundGroup)
                    widget.get_effect('blur')?.set({brightness: 1, radius: 0});
            });
        // The MountOS wallpaper has its logo right behind the clock and the
        // password box, so show the version with the logo lower.
        this._injections.overrideMethod(UnlockDialog.prototype, '_createBackground',
            original => function (monitorIndex) {
                original.call(this, monitorIndex);
                const wallpaper = new Gio.Settings({schema_id: 'org.gnome.desktop.background'});
                if (wallpaper.get_string('picture-uri') !== `${PICTURES}/wallpaper.png`)
                    return;
                const widget = this._backgroundGroup.get_last_child();
                widget.add_child(new St.Widget({
                    width: widget.width,
                    height: widget.height,
                    style: `background-image: url("${PICTURES}/lockscreen.png"); background-size: cover;`,
                }));
            });
    }

    // Also runs on the lock screen, because it changes how that looks.
    disable() {
        this._injections.clear();
        this._injections = null;
    }
}
