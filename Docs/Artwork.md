# Floppy artwork

Floppy’s [bird](../Sources/Floppy/Resources/FloppyBird.png) is a single-color outline with a folded wing. The [Core Graphics drawing](../Scripts/Artwork.swift) uses the same curves for the desktop app, menu bar, Dock and offline reader.

The [menu bar item](../Sources/Floppy/MenuBar.swift) uses the outline as an 18-point template. macOS chooses its foreground color against the menu bar background, including when Increase Contrast is on.

The default app icon has a white outline on a deep green tile. [FloppyDock](../Sources/Floppy/Desktop.swift) controls visibility and leaves the icon to macOS, so the running app follows the same system icon style as Finder and the pinned Dock icon. Floppy’s window appearance setting is independent.

## Overview landscape

The [lake illustration](../Sources/Floppy/Resources/Lake.jpg) is bundled locally. SwiftUI crops from the trailing edge to keep the sunrise in view and shades the text area for contrast. All labels and the storage bar are native views.

<details>
<summary>Original prompt for the built-in image generator</summary>

Create an ultra-wide 3.5:1 panoramic wallpaper, an exquisite modern screen-printed landscape illustration of a misty emerald alpine lake at sunrise. Far RIGHT at 78% width a small pale butter-yellow sun disk, five tiny dark flying birds, layered jade and seafoam mountain ridges receding into a luminous soft apricot and mint sky, a glimmering winding ribbon of water reflecting the sun, detailed silhouetted pines framing the right edge. Deep forest teal pine-covered slope fills the entire LEFT HALF in quiet dark shadow as negative space. Rich atmospheric gradients, crisp shaped silhouettes, delicate stippled paper grain, elegant restrained Japanese woodblock influence, premium macOS wallpaper. Important details inside the middle horizontal band for wide cropping. Full bleed. No text, borders, people, logos, or UI.

</details>

## Workspace landscapes

[Scenery.swift](../Sources/Floppy/Scenery.swift) pairs each page with its own artwork and sidebar accent. The same scene stays with a page as its content changes. Welcome panels have room for a taller illustration. Table headers crop around a focal point to keep space for rows.

| Workspace | Scene |
| --- | --- |
| Overview | Lake sunrise |
| Space Map | Ringed planet and orbital tracks |
| Free Up Space | Desert caravan |
| Organize | Redwood grove |
| Sharing | Lighthouse on the coast |
| Cloud Drive | Snowy peaks |
| Activity | Autumn railway |
| Recently Deleted | Cherry blossom bridge |
| Applications | City at dusk |
| Automations | Wind farm |
| Agents | Aurora over an observatory |
| Local folders and disks | Harbor |
| Synced folders | Cloud banks |
| Private vaults | Blue prism |
| Settings | Jade ribbons |

[CanvasArtwork.swift](../Sources/Floppy/CanvasArtwork.swift) draws the planet, clouds, prism and ribbons at the current window size. The other illustrations are local JPEGs made with the built-in image generator. All text and controls remain native. The app loads panoramas on demand and caches up to four.

Run `FLOPPY_LAYOUT_OUTPUT="$PWD/.build/screens" Scripts/test-layout.sh` to check the scene assignments, artwork files and sidebar contrast and to render examples at several sizes in both appearances.

<details>
<summary>Original prompts for Coast, Grove and Peaks</summary>

Each prompt used this common opening.

Create a panoramic 3.5:1 wallpaper, exquisite modern screen-printed landscape illustration in a series of premium macOS nature wallpapers. Rich atmospheric gradients, crisp silhouettes, subtle stippled paper grain, elegant restrained Japanese woodblock influence. Put focal details on the RIGHT, within the middle horizontal band for cropping. Left half in quiet dark pine teal shadow for negative space. Full bleed. No text, borders, people, logos, or UI.

Each scene used one of these endings.

- **Coast** A glowing lighthouse on a rocky headland at 77% width, beam of light through mist, turquoise ocean waves, distant layered islands at twilight, luminous powder blue and blush sky. Shadowy coastal pines on left.
- **Grove** A winding footpath through a sunlit grove of ancient tall redwood trees, dappled golden afternoon sunbeams slant from upper right through the jade forest canopy and illuminate vibrant lime ferns and tiny orange wildflowers, hazy layers of trunks, deepest shadow on left.
- **Peaks** A beautiful luminous snowcapped mountain peak in pink alpenglow rising above rolling layers of lavender clouds at 76% width, a thin crescent moon and three tiny soaring birds, serene periwinkle and soft peach sky at blue hour, dark indigo and deep teal silhouettes of fir trees on left.

</details>

## Updating the artwork

Run these commands from the project root after changing the drawing.

```sh
mkdir -p .build/art/Floppy.iconset
swift Scripts/Artwork.swift .build/art --update
Scripts/build.sh
```

The update writes the transparent 1024-pixel bird shared by the desktop app and README. It also embeds a light 64-pixel copy in the offline recovery reader. Regular builds generate the Dock and Finder icon set. The smallest sizes use a slightly larger bird and a heavier stroke.

## Native controls

The desktop app uses SwiftUI with system materials. Dark Mode uses a true black canvas, graphite surfaces and emerald accents. Choose Light Mode or System in Settings under Desktop to change the app appearance. The standalone offline reader uses the black palette. Reduce Motion, Reduce Transparency and Increase Contrast follow macOS.

- [Liquid Glass UI](https://liquidglass.onemorethink.dev/) supplies the interaction and sizing model for GlassTabs and GlassLens. The macOS version uses SwiftUI glass and keyboard controls. It needs no browser, JavaScript runtime or network connection.
- [SwiftPieces](https://swiftpieces.com/) supplies the basis for MatchHighlight and RelativeTime in SearchAndTime.swift. These are local adaptations for the Mac app.
- The [third-party notices](../Sources/Floppy/Resources/Notices.txt) ship in the app bundle.
