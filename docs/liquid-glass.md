# Liquid Glass

Foxtail's glass material: what it models, how it is rendered, and how to tune
it. The source is [`shell/shaders/liquidglass.frag`](../shell/shaders/liquidglass.frag),
drawn by [`shell/components/Glass.qml`](../shell/components/Glass.qml).

## What it is

A physically inspired approximation of a slab of glass with a curved bevel,
seen straight on. It is not a simulation: every effect is a closed-form
approximation cheap enough to run on an integrated GPU, over several dozen
glass surfaces at once. The goal is that the result reads as *glass* - a
material with depth that bends what is behind it - rather than a translucent
rectangle with a blur.

## The physics, and where each piece lives in the shader

| Principle | What it says | In the shader |
|---|---|---|
| **Signed distance field** | The silhouette as a distance function: cheap antialiasing, and its gradient is the surface's outward direction. | `sdSuperellipse` / `sdRoundBox` blended by `cornerSoftness`; `gradAt` takes the gradient by central differences. |
| **Continuous (Apple) corners** | A rounded rectangle whose corners follow a superellipse, not a circle: the curve has no curvature jump where it meets the straight edge. | `sdSuperellipse` (a superellipse SDF blended towards a circular arc as the radius approaches half the box). |
| **Surface curvature / dome** | Across the bevel the surface rises from the lip to the flat centre. Its slope is the surface tilt. | `dome(t)` = `(1-(1-t)^k)^(1/k)`, k = 3, from `t = inset / bezel`; `slope` is its analytic derivative, scaled by `thickness`. |
| **Snell's law** | A ray crossing into glass bends towards the normal: `sin θt = sin θi / n`. The sideways shift per unit depth is `tan(θi − θt)`. | `lensShift(sinA, n)`; the shift is applied along the inward direction, `refraction` deep at the lip. |
| **Dispersion** | The index of refraction depends on wavelength: blue bends more than red. | The lens samples the backdrop three times at `ior - split`, `ior`, `ior + split` and keeps R, G, B respectively. |
| **Fresnel (Schlick)** | Reflectance rises with the viewing angle: `F = F0 + (1-F0)(1-cosθ)^5`, `F0 = ((n-1)/(n+1))²` (≈ 0.04 for glass). At grazing angles the surface is a mirror. | `F` from `NdotV`; it drives the rim sheen and the specular term. This is why the rim lights up instead of needing an arbitrary fade. |
| **Specular / microfacet** | A rough surface scatters a highlight: the GGX normal distribution `D = a²/(π((N·H)²(a²-1)+1)²)` with `a = roughness²`. | The GGX block, times `F` and the key light. `roughness` widens the highlight. |
| **Beer-Lambert absorption** | Light is absorbed exponentially along its path: `T = exp(-σ L)`. The bevel is where the path through glass is longest. | `σ` derived from the tint colour, `L` from the dome height; multiplies the lensed colour. |
| **Caustics** | Light refracted through the glass gathers where the surface curves most, at the far edge. | A gaussian band just inside the bottom lip, warm-tinted, gated by the light direction. |
| **Environment reflection** | The rim mirrors what surrounds it. | Fresnel-weighted sheen whose direction follows the key light; the backdrop itself provides the material's colour context. |
| **Adaptive tint** | A real tinted glass must keep text legible over anything. | The tint alpha is raised toward what the backdrop under it needs for contrast (`adapt`, `contrast`). |

Two deliberate departures from a strict physical model:

- The **lensing uses the dome slope analytically** rather than tracing rays:
  for a thin bevel the single-interface approximation is accurate to a few
  percent and costs one `asin`/`tan`.
- The **middle of the glass hands over to the compositor's live blur**.
  Hyprland blurs whatever is behind the (partly transparent) surface; the
  shader only paints the lensed band, the tint and the highlights.

## How a pixel is composed

For each pixel of the glass:

1. `d` = distance to the silhouette; the edge is antialiased with `fwidth`.
2. `t` = depth into the bevel (0 at the lip, 1 on the plateau); the dome gives
   the surface slope and normal.
3. The lensed colour is the backdrop refracted along the normal, split into
   RGB by dispersion, frosted by `frost` (clarity and roughness).
4. Absorption and a vibrancy blend with the frosted backdrop give the
   material its depth.
5. The lensed band fades toward the middle (`band`), where the adaptive tint
   covers instead, over Hyprland's live blur.
6. Fresnel rim sheen, a GGX highlight, the bevel shade and the press glow
   are added on top.

## Parameters (`Glass.qml`)

| Property | Default | Meaning |
|---|---|---|
| `ior` | 1.5 | Index of refraction. Window glass is 1.5; higher bends more. |
| `fresnel` | 1.0 | Strength of the angle-dependent rim reflectance. |
| `roughness` | 0.12 | 0 = mirror-smooth (tight highlight, sharp lens), 1 = fully frosted. |
| `specular` | 1.0 | Strength of the GGX key-light highlight. |
| `absorption` | 0.18 | Beer-Lambert optical density: deeper colour at the bevel. |
| `caustic` | 0.5 | Light gathered through the bottom edge. |
| `cornerSoftness` | 1.0 | 0 = circular corners, 1 = Apple continuous corners. |
| `refraction` | min(24, bezel·0.95) | How far the rim pulls the backdrop, px. |
| `dispersion` | 0.5 | Chromatic split of the lens. |
| `bezel` | min(24, min(w,h)·0.4) | Width of the curved rim, px. |
| `thickness` | 1.6 | Dome height relative to the bezel: how steep the surface is. |
| `clarity` | 0.95 − 0.35·tint | How clear the lens is at the lip. |
| `rimLight` | 0.9 dark / 1.15 light | Strength of the rim light. |
| `rimOpacity` | 0.9 | How strongly the lensed band covers the live blur. |
| `adapt` | 1.0 | How much the tint follows the backdrop for contrast. |
| `contrast` | the Appearance slider | 0 = Clear, 1 = Tinted. |

Some of these are also exposed in **System Settings ▸ Appearance ▸ Glass**,
saved in `settings.json`: the Liquid Glass switch, the Clear/Tinted slider,
**Refraction** (a multiplier on `refraction`), **Frost** (`roughness`),
**Index of refraction** (`ior`) and **Edge depth** (`absorption`), plus
"Refract windows behind glass" and Reduce transparency.

### Settings keys

| Key | Default | Control |
|---|---|---|
| `liquidGlass` | true | Liquid Glass |
| `glassTint` | -1 (unset) | Glass style slider; `glassTinted` is the older on/off |
| `glassRefraction` | 1.0 | × `refraction` |
| `glassRoughness` | 0.12 | Frost |
| `glassIor` | 1.5 | Index of refraction |
| `glassAbsorption` | 0.18 | Edge depth |
| `refractWindows` | true | Refract windows behind glass |

Older `settings.json` files without these keys get the defaults.

Existing callers keep working: every property has a default, and the material
still switches between classic vibrancy and Liquid Glass with the
`liquidGlass` setting.

## Performance

- Two textures per glass surface (a sharp backdrop and its blurred copy),
  shared per screen by the popover overlay and the wallpaper backdrop.
- Five texture reads per pixel in the worst case (three for the lens,
  one frosted, one for the tint's luminance), no loops.
- The shader compiles to GLSL ES 100 for the widest hardware support; it
  uses only `texture()`, no mip-level reads.
- Glass surfaces are only drawn when visible; the backdrop snapshot is taken
  while no popover is showing, so the glass never samples itself.

## Known limitations

- **Refraction is a screen-space approximation.** It bends a snapshot of
  what is behind; content that moves while a popover is open does not animate
  inside the lensed rim (the frosted middle is live).
- **No true reflections.** The rim light comes from the key light, not from
  the mirrored surroundings; a coloured neighbour does not tint the rim the
  way it does in a real mirror-finish glass.
- **Single interface.** The shader treats the glass as one refracting
  surface; light crossing both faces of the slab is not modelled.
- **The dome is isotropic.** The bevel width is uniform, so a very wide and
  very short glass gets the same bevel as a square one (macOS also keeps a
  uniform bevel; it just looks different on extreme aspect ratios).
- **Software rendering** (VMs without 3D acceleration) is much slower; Liquid
  Glass can be turned off in Control Center, and Reduce Transparency makes
  surfaces solid.
