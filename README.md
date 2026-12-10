# Switchyard

A small, standalone 3D tactics game built in Godot 4.5.1. Lead three crew members through a tram depot, use cover in the yard or enter the workshop to flank the three guards. Eliminating the guards secures the depot. Losing the crew ends the encounter.

To share the committed source from a Git checkout, use `git archive --format=zip --output=builds/Switchyard-source.zip HEAD`. The checkout contains the game assets, tests, and art generators. Local tools and outputs such as binaries and recordings are ignored.

## Run from source

Open a terminal in the folder containing `project.godot`. The installer for your OS downloads the standard Godot 4.5.1 editor and matching export template archive, about 1.4–1.5 GB on a fresh install. It installs the editor and the required desktop release templates under `.toolchain/`, creates the build output folders, and prints the absolute path to the editor. Rerunning it reuses a complete installation. [Official Godot archives](https://github.com/godotengine/godot-builds/releases/tag/4.5.1-stable)

### Linux

On x86-64 or ARM64 Linux, run the installer with Bash, `curl`, `unzip`, and `sha256sum` available.

```sh
bash scripts/install.sh
```

Set `godot` to the printed editor path. This example is for x86-64. On ARM64 use `linux-arm64` in place of `linux-x86_64`.

```sh
godot="$PWD/.toolchain/godot-4.5.1/linux-x86_64/godot"
"$godot" --headless --editor --import
"$godot"
```

### macOS

On Apple silicon or Intel Macs, the installer uses the system Bash, `curl`, `ditto`, `unzip`, and `shasum`. Both architectures use the same universal editor.

```sh
bash scripts/install.sh
godot="$PWD/.toolchain/godot-4.5.1/macos-universal/Godot.app/Contents/MacOS/Godot"
"$godot" --headless --editor --import
"$godot"
```

### Windows

Run the installer in Windows PowerShell 5.1 or newer from the project folder.

```powershell
.\scripts\install.ps1
```

If PowerShell's execution policy blocks the script, run `powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\scripts\install.ps1` to allow it for that process. Set `$godot` to the printed console editor path. This example is for x86-64. On ARM64 use `windows-arm64` in place of `windows-x86_64`.

```powershell
$godot = (Resolve-Path '.toolchain\godot-4.5.1\windows-x86_64\godot_console.exe').Path
& $godot --headless --editor --import
& $godot
```

On all three platforms you can also open the project in the editor and press **F5** to play. Start it with `"$godot" --editor` on Linux or macOS, or `& $godot --editor` on Windows. Windows also includes a graphical `godot.exe` alongside the console editor.

For an offline install, put the official 4.5.1-stable editor archive for your OS and architecture and `Godot_v4.5.1-stable_export_templates.tpz` in one directory with their original filenames. Set `SWITCHYARD_GODOT_ARCHIVES` to that directory before running the installer, using `export SWITCHYARD_GODOT_ARCHIVES="/path/to/archives"` in Bash or `$env:SWITCHYARD_GODOT_ARCHIVES = 'C:\Godot archives'` in PowerShell. The installers verify the archives against their pinned SHA-256 checksums.

## Play

| Control | Action |
| --- | --- |
| Click a squadmate, click its card, or press 1–3 | Select the active soldier |
| Hover a reachable tile | Inspect the route, movement cost, cover, remaining AP, and shots available from that position |
| Click inside the solid teal or amber boundary | Move up to four steps for 1 AP. Amber marks the last AP |
| Click a tile in the dashed amber range | Pin a five- to eight-step route. Select **Move · 2 AP** or press Enter to commit |
| Hover a hostile, then click | Inspect the hit chance, damage on a hit, and cover or flank modifiers |
| Click a guard in the current doorway list | Lean out and inspect the shot from the jamb |
| Fire / Enter | Confirm the locked shot or explosive action |
| Esc / right-click while aiming or planning a two-action move | Cancel without spending an action |
| Carbine | Choose a hostile or fuel drum, inspect the shot, then select Fire |
| G / Grenade with Ivo | Choose a tile or wall up to five tiles away. Inspect the chain, then select Throw |
| Click a marked fuel drum | Inspect the blast and select Fire to detonate it |
| WASD, arrow keys, middle-button drag, or trackpad pan | Pan the camera |
| Scroll, pinch, or +/− | Zoom |
| Tab / Enter | Cycle available squadmates / end the turn |
| Outfit or F | Change the selected soldier’s face, headgear, pack, and coat. Drag to rotate the soldier. |
| Esc / F11 | Open or close the menu / toggle fullscreen |

In Depot operations, **Battlefield resolution** shows the 3D render dimensions and cycles through **Native**, **720p cap**, and **540p cap**. Native is the default. The optional caps fit the 3D scene within 1280 × 720 or 960 × 540. The 540p option also simplifies shadows. The interface stays at display resolution in every preset. Upgrading from the earlier default 720p cap restores Native and keeps saved outfits.

Crew and guards stand with their weight over one boot. Beside a tram or tall wall they stay upright and turn slightly toward its edge. Behind low cover they plant the front boot and lower the rear knee to the ground. The tallest adjacent cover sets the stance. Destroying that cover can bring a soldier back to their feet.

Mira’s close-cut jacket and quick first step, Vale’s broad back and heavier landing, and Ivo’s longer stride carry through the battlefield and outfit screen. On a longer route the runner pitches forward, takes the landing through the hips and shoulders, and shortens the last two steps before cover.

The workshop walls run between tiles. The west door is one tile wide and the south entrance is two. Stop beside a jamb to see its **From this tile** list. **Via doorway** marks a sight line through an opening. Click the guard or their row to lean, then fire for 1 AP or cancel for free. Guards can return fire through the same opening. The jamb protects against a shot from its covered side, and stopping in the opening leaves the soldier exposed to that direction.

Each soldier has two action points per round. One AP buys four walking steps, a carbine shot, or a grenade throw. The route follows the shortest open path around obstacles and living units. Its color changes where the second action starts, and the remaining movement boundary and route are amber when the soldier has one AP left. The **From this tile** list shows visible guards, their distance, and their hit odds even when the move would spend the last AP. Guards beyond the carbine’s range are marked **Out of range**. Shields show the protected tile edges. A half-filled shield marks low cover, and a solid shield marks the tram or a workshop wall.

Hover an available equipment slot to see its circular range guide around the selected soldier. Shot range is eight tiles and grenade throw range is five tiles, counted horizontally and vertically. Targeting also requires a clear line of sight. Within three tiles the base shot chance is 85%. Each additional tile costs 5 percentage points. Half cover costs 20 and full cover costs 40. Bypassing the target’s remaining cover adds 10 and turns the marker yellow. A target without adjacent cover is labeled Exposed. Legal shots use the displayed chance, clamped to 10–95%. An intact wall crossing the sight line disables Fire.

Ivo and the Warden each start with one grenade. A grenade or fuel drum affects a three-by-three area and can trigger nearby drums. The preview shows the entire chain and names anyone caught. Every affected unit takes three damage, including allies, once per chain. When a grenade hits a panel, the blast centers on the tile against its struck face. The orange marks identify every panel that will break. Destroyed cover and wall panels leave walkable rubble. The tram stays intact.

Each squad card shows the equipped portrait, full name, health, AP, and counts for both the carbine and grenades. Mira and Vale start with zero grenades and Ivo carries one. Click anywhere on a card to select its owner. The selected character’s equipment strip shows each action’s AP cost. Choose an item, pick a target, then confirm Fire or Throw. A confirmed throw immediately updates the count on Ivo's card. Fallen crew and guards keep their outfit and equipment on the ground until restart. Their tiles stay traversable. Squad outfits and the battlefield resolution setting persist across launches.

## Build desktop releases

Use the same `godot` variable and project directory as above. The three presets in [export_presets.cfg](export_presets.cfg) write the following release builds.

| Preset | Output | How to play |
| --- | --- | --- |
| Linux | `builds/linux/Switchyard.x86_64` | Run the executable on x86-64 Linux |
| Windows Desktop | `builds/windows/Switchyard.exe` | Open the x86-64 executable on Windows |
| macOS | `builds/Switchyard-macOS.zip` | Extract the archive and open Switchyard on an Intel or Apple silicon Mac |

From Bash on Linux or macOS, run the command for each target you want.

```sh
"$godot" --headless --export-release "Linux" builds/linux/Switchyard.x86_64
"$godot" --headless --export-release "Windows Desktop" builds/windows/Switchyard.exe
"$godot" --headless --export-release "macOS" builds/Switchyard-macOS.zip
```

In PowerShell, use the console editor.

```powershell
& $godot --headless --export-release "Linux" builds/linux/Switchyard.x86_64
& $godot --headless --export-release "Windows Desktop" builds/windows/Switchyard.exe
& $godot --headless --export-release "macOS" builds/Switchyard-macOS.zip
```

The macOS preset uses ad-hoc signing for local development. Public distribution with standard Gatekeeper verification requires Developer ID signing and notarization.

## Verification

After the initial import, run both the rules tests and the mouse-and-keyboard mission playthrough. The first command checks the tactical rules. The second drives the game from the opening turn through combat, victory, and restart. Both print a pass/fail count and exit with status zero on success.

```sh
"$godot" --headless --script res://tests/battle_test.gd
"$godot" --headless --fixed-fps 60 -- --check-mission
```

```powershell
& $godot --headless --script res://tests/battle_test.gd
& $godot --headless --fixed-fps 60 -- --check-mission
```

The checks cover four-, five-, eight-, and nine-step routes, detours, AP costs, preview odds, doorways and breaches, casualties, inventory, and outfits. The mission measures muzzle alignment, standing knee bend, kneeling contact, and planted-foot drift.

To watch the playthrough and measure frame times, run `"$godot" --fullscreen -- --check-mission` or `& $godot --fullscreen -- --check-mission`. The same arguments work with the exported game executable for your platform. Append `--capture-dir=/absolute/path` with a writable folder to save gameplay images. The legacy `--900p` diagnostic sets a 5/6 scale for the playthrough. Mission checks leave saved preferences alone.

On the Quanta mini PC, open PowerShell in the folder containing `Switchyard.exe` and leave the game window focused during the run.

```powershell
$benchmarkLog = Join-Path $PWD 'benchmark-720p.log'
& .\Switchyard.exe --log-file $benchmarkLog --windowed --resolution 1280x720 --disable-vsync --max-fps 0 -- --check-mission --benchmark-720p
```

The log reports the adapter, render size, and frame times for panning, movement, combat, and explosions with camera motion. The 60 FPS target is a 95th-percentile frame time of 16.7 ms or less and a 99th-percentile frame time of 25 ms or less in each phase. The benchmark reports `pass`, `fail`, or `invalid`. Use `--benchmark-540p` and a different log filename to measure the lower preset in the same window size.

## Artwork

Godot imports the supplied character models, textures, and equipment icons directly. To regenerate artwork, the scripts under `art/crew_source/` and `art/depot_source/` use Python 3 with NumPy and Pillow. The depot texture scripts use Arial Bold on Windows and Liberation Sans Bold on Linux. Set `SWITCHYARD_ART_FONT` to a bold TrueType font path to override that default.

Godot and its bundled libraries are credited in [the engine notices](LICENSE-engine.txt).
