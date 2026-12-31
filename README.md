# Topping DX5 II Volume Control

Version **1.0.0** · [Changelog](CHANGELOG.md)

A macOS menu-bar app for the **Topping DX5 II** USB DAC and headphone amplifier.
It reads and adjusts the DAC’s hardware volume over USB HID. It works locally
without a Topping account or web service. Connect one DX5 II over USB for use
with the app.

<p align="center">
  <a href="https://github.com/sgorman71/topping-dx5ii/actions/workflows/validate.yml"><img alt="build inputs status" src="https://img.shields.io/github/actions/workflow/status/sgorman71/topping-dx5ii/validate.yml?branch=main&amp;label=build%20inputs"></a>
  <a href="#build-and-install"><img alt="platform macOS" src="https://img.shields.io/badge/platform-macOS-007ec6"></a>
  <a href="#build-and-install"><img alt="Python 3.12" src="https://img.shields.io/badge/Python-3.12-007ec6"></a>
  <a href="LICENSE.md"><img alt="license Personal Use" src="https://img.shields.io/badge/license-Personal%20Use-5555aa"></a>
</p>

![Volume popover showing the Topping DX5 II at −53.0 dB with a slider, Mute button, and Settings gear](docs/screenshots/volume.png)

Screenshots show the app running with mock DAC data.

## Using the app

- **Click the speaker icon** to see the current level. Drag the slider to preview
  the new dB value. The app sends the final value when you release the slider.
- **Mute** sets the DX5 II to **−99 dB**. **Unmute** sets it to **−55 dB**. Both
  actions use fixed hardware levels.
- **Click the gear** to open Settings. Right-click the speaker icon for **About**,
  **Settings…**, or **Quit Topping DX5 II Volume Control**.

### Keyboard volume keys

Open **Settings… → System Volume** and turn on **Use Keyboard Volume Keys**.
Select **DX5 II** as your macOS output. Volume Up and Volume Down then change
the DAC’s hardware volume. The keys pass through to macOS when you switch to
another output. They leave a muted DAC muted.

**Volume change per tap** defaults to **0.5 dB**. Choose **Device step** or
**0.5, 1, 2, 3, 4, or 5 dB**. If the DAC uses 1 dB increments, the 0.5 dB
choice uses 1 dB. Holding a key moves one step. Up to four quick taps can wait
while a hardware update finishes, and upward taps of 2 dB or more are sent
individually.

![System Volume settings with the keyboard volume keys toggle and the default 0.5 dB per tap selected](docs/screenshots/settings.png)

If you use SoundSource, leave its DX5 II Output at 100% with Boost off when
using the DAC as your everyday volume control. If both apps adjust volume on
the same keypress, turn off **Super Volume Keys** for the DX5 II in
SoundSource. [SoundSource volume key guide](https://rogueamoeba.com/support/knowledgebase/?showArticle=SS-SVK)

## Build and install

If upgrading, quit the previous app before starting this build. The bundle identifier and preference keys are unchanged. Keep only one copy running so keyboard shortcuts reach the intended app.

Use an Apple Silicon Mac with Xcode Command Line Tools and Homebrew. Install
Homebrew Python 3.12 and the HIDAPI shared library:

```zsh
brew install python@3.12 hidapi
```

From the repository root, create a build environment and install both HID
bindings. PyPI’s `hid` package provides the Python module, and `hidapi`
provides the compiled extension. The build copies both into the app.
Homebrew Python 3.12 and the Homebrew HIDAPI library are runtime prerequisites.

```zsh
/opt/homebrew/opt/python@3.12/bin/python3.12 -m venv .build-venv
.build-venv/bin/python -m pip install 'hid==1.0.9' 'hidapi==0.15.0'
./build-native-app.sh
```

Quit the app and move any existing copy out of `/Applications` before copying
the new bundle from `dist/`. This includes the earlier bundle named
`Topping DX5 II Native.app`. Your saved settings carry over.

```zsh
ditto 'dist/Topping DX5 II Volume Control.app' '/Applications/Topping DX5 II Volume Control.app'
open '/Applications/Topping DX5 II Volume Control.app'
```

### macOS permissions

In **System Settings → Privacy & Security**, add or enable the copy from
**Applications**. Quit and relaunch the app after changing a permission.

| What you want to use | Where to allow the app |
| --- | --- |
| Read and change the DAC volume over USB | **Input Monitoring** |
| Intercept the Mac’s Volume Up and Volume Down keys | Use **Open Privacy & Security** in the app’s alert and follow the pane it names for your macOS version. |

The keyboard permission pane is **Accessibility** on macOS 26 and earlier,
**Device Control and Data Access** on macOS 27.0–27.2, and **System & App
Protection Override** on macOS 27.3. After relaunching, return to **Settings…**
and enable **Use Keyboard Volume Keys**. If a permission list still shows the
old app name, add the current bundle from Applications.
[Apple’s macOS permission changes](https://developer.apple.com/news/?id=oqng0zjk)

## Troubleshooting

- **“macOS denied USB access”** — Check **Input Monitoring** for the current
  app bundle, then quit and relaunch it.
- **“No response from DX5 II”** — Check the USB connection and close Topping
  Home or another app that has opened the DAC’s USB control interface.
- **Volume keys change the wrong volume** — Select **DX5 II** as the macOS
  output. Check **Use Keyboard Volume Keys**, the keyboard permission above,
  and the SoundSource setting if you use it.
- **The app opens without a window** — Look for the speaker icon in the menu
  bar. The app runs there without a Dock icon.

## Credits and licenses

Topping DX5 II Volume Control is maintained by [sgorman71](https://github.com/sgorman71).
The original app and its source are available under the
[Personal Use License](LICENSE.md). Third-party components have their own
licenses below. **About Topping DX5 II Volume Control** opens the project,
this README, and the bundled notices.

The screenshot below shows an earlier build with the previous display name.

![About window showing the GitHub and README links, contributor credits, and the license notices button](docs/screenshots/about.png)

- [toppingctl](https://github.com/gjcourt/toppingctl) by George Courtsunis
  supplies the Topping USB protocol implementation.
  [Apache 2.0 license](toppingctl_upstream/LICENSE)
- [pyhidapi](https://github.com/apmorton/pyhidapi) by Austin Morton provides
  the Python ctypes binding. [MIT license](docs/licenses/pyhidapi-mit.txt)
- [cython-hidapi](https://github.com/trezor/cython-hidapi) and
  [HIDAPI](https://github.com/libusb/hidapi) provide the bundled compiled
  binding and embedded library. [cython-hidapi BSD notice](docs/licenses/cython-hidapi-bsd.txt)
  · [HIDAPI BSD notice](docs/licenses/hidapi-bsd.txt)
