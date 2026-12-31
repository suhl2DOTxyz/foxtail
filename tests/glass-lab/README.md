# Glass lab

An isolated harness for the Liquid Glass shader
([`shell/shaders/liquidglass.frag`](../../shell/shaders/liquidglass.frag)):
it draws several glass samples with different materials over a busy test
pattern (fine stripes, hard-edged blocks, text), so changes to the optics can
be judged on their own, without the desktop around them.

Run it on any Qt Quick with OpenGL (on a headless machine, under Xvfb):

```sh
# a real display
qml glasslab.qml

# headless, then look at glasslab.png
Xvfb :99 -screen 0 1400x900x24 &
DISPLAY=:99 QT_QPA_PLATFORM=xcb QSG_RHI_BACKEND=opengl LIBGL_ALWAYS_SOFTWARE=1 \
    qml glasslab.qml &
sleep 8
DISPLAY=:99 import -window root glasslab.png
```

After changing the shader, rebuild it first:

```sh
/usr/lib/qt6/bin/qsb --glsl "100 es,120,150" --hlsl 50 --msl 12 \
    -o shell/shaders/liquidglass.frag.qsb shell/shaders/liquidglass.frag
```

The `Sample` component takes the same parameters as
[`Glass.qml`](../../shell/components/Glass.qml) (`ior`, `roughness`,
`fresnel`, `absorption`, `caustic`, `refraction`, `bezel`, …), so a material
tuned here maps straight onto a real surface. `shotDelay` in `glasslab.qml`:
set it above 0 to have the lab grab and save `glasslab.png` by itself.
