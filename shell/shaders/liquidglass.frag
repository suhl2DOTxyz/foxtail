#version 440
// Foxtail "Liquid Glass" material, physically inspired.
//
// Modelled on how a real slab of glass behaves at its edge, in layers:
//
// Shape.  The footprint is a rounded rectangle with Apple-style continuous
//         corners (a superellipse blended into a circular arc). Its distance
//         field gives the surface normal by central differences, so the
//         lighting is exact for every corner shape.
// Dome.   Across the bevel the surface rises like a squircle,
//         h(t) = (1 - (1-t)^k)^(1/k), meeting the flat middle with zero slope.
// Lensing. The surface normal refracts a straight-down view ray (Snell's
//         law), so the rim shows the backdrop from slightly further in:
//         content under the edge is magnified and bends as it passes
//         beneath. Blue bends a little more than red (dispersion).
// Fresnel. Schlick's approximation of the angle-dependent reflectance: the
//         more the surface turns away from the eye, the more it mirrors.
//         This is what lights the rim, rather than an arbitrary falloff.
// Specular. A GGX microfacet highlight from the key light; roughness
//         spreads it out.
// Absorb. Beer-Lambert over the path through the glass: the bevel is where
//         the light travels furthest, so the edge deepens in colour.
// Caustic. Light gathered through the bottom edge.
// Tint.   Adaptive, so text on the glass keeps its contrast.
//
// The compositor blurs whatever is behind this layer live (hypr/foxtail.lua);
// the shader paints the lensed band, the tint and the highlights on top, and
// hands over to the live blur toward the middle.

layout(location = 0) in vec2 qt_TexCoord0;
layout(location = 0) out vec4 fragColor;

layout(std140, binding = 0) uniform buf {
    mat4 qt_Matrix;
    float qt_Opacity;
    vec2 itemSize;      // px
    vec4 screenRect;    // item rect on the backdrop, normalized (x, y, w, h)
    float radius;       // corner radius, px
    float bezel;        // width of the curved rim, px
    float thickness;    // dome height relative to the bezel width
    float refraction;   // largest inward displacement (at the lip), px
    float dispersion;   // chromatic split, 0..1
    vec4 tint;          // rgb + base amount (non-premultiplied)
    float rimLight;     // strength of the specular sheen
    float dark;         // 0 light, 1 dark
    vec2 light;         // light position in item coords (0..1, may lie outside)
    float rimOpacity;   // how strongly the lensed band covers the live blur
    float exposure;     // brightness of what sits behind (e.g. 0.75 under a 25% dim)
    float adapt;        // 0..1: raise the tint where the backdrop fights the text
    float contrast;     // 0 "Clear" .. 1 "Tinted" (macOS 26.1 Liquid Glass setting)
    float materialize;  // 0..1: lensing and sheen ramp in as the glass appears
    float clarity;      // 0..1: how clear (unfrosted) the lens is at the lip
    vec3 press;         // xy: where it is pressed (item coords), z: glow 0..1
    // Physical parameters (exposed by components/Glass.qml).
    float ior;            // index of refraction of the glass (1.5 = typical glass)
    float fresnel;        // strength of the Fresnel reflectance
    float roughness;      // 0 = mirror-smooth, 1 = fully frosted
    float specular;       // strength of the GGX highlight
    float absorption;     // Beer-Lambert optical density of the tint
    float caustic;        // light gathered through the bottom edge
    float cornerSoftness; // 0 = circular corners, 1 = Apple continuous corners
};
layout(binding = 1) uniform sampler2D backdrop;   // sharp(ish) snapshot
layout(binding = 2) uniform sampler2D blurred;    // the same, frosted

const float PI = 3.14159265;

// ---- geometry ----
float sdRoundBox(vec2 p, vec2 halfSize, float r) {
    vec2 q = abs(p) - halfSize + vec2(r);
    return length(max(q, 0.0)) + min(max(q.x, q.y), 0.0) - r;
}

// Apple's continuous corners: a superellipse whose exponent blends to a
// circular arc as the radius approaches half the box. q = abs(p).
float sdSuperellipse(vec2 q, vec2 halfSize, float radius) {
    float r = min(radius, min(halfSize.x, halfSize.y));
    float eff = r * 1.528665;
    vec2 delta = q - halfSize + vec2(eff);
    vec2 p = max(vec2(0.0), delta / max(eff, 1e-4));
    float lenP = length(p);
    float mx = max(p.x, p.y);
    float mn = min(p.x, p.y);
    float ratio = mx > 0.0 ? clamp(mn / mx, 0.0, 1.0) : 0.0;
    // Polynomial approximation of the superellipse's radial correction.
    float poly = 3.156009912 - ratio * 0.926054001;
    poly = poly * ratio - 3.641220093;
    poly = poly * ratio + 1.268030047;
    poly = poly * ratio + 0.268530995;
    float denom = 1.0 - ratio * ratio * clamp(lenP, 0.0, 1.0) * poly;
    float dSuper = lenP + 1.0 - 1.0 / max(denom, 1e-4);
    vec2 circ = max(vec2(0.0), p * 1.528665 - vec2(0.528665));
    float dCirc = length(circ) * 0.654165566 + 0.345834434;
    float k = clamp((1.528665 - min(halfSize.x, halfSize.y) / max(r, 1e-4)) * 1.891557217, 0.0, 1.0);
    float blend = mix(dSuper, dCirc, k);
    float inside = min(max(q.x - halfSize.x + mix(eff, r, k),
                           q.y - halfSize.y + mix(eff, r, k)), 0.0);
    return inside + eff * (blend - 1.0);
}

float distAt(vec2 p, vec2 halfSize) {
    float r = min(radius, min(halfSize.x, halfSize.y));
    float dRound = sdRoundBox(p, halfSize, r);
    float dSuper = sdSuperellipse(abs(p), halfSize, radius);
    return mix(dRound, dSuper, clamp(cornerSoftness, 0.0, 1.0));
}

// Outward unit normal of the silhouette (the SDF grows outwards).
vec2 gradAt(vec2 p, vec2 halfSize) {
    const float e = 0.75;
    vec2 g = vec2(distAt(p + vec2(e, 0.0), halfSize) - distAt(p - vec2(e, 0.0), halfSize),
                  distAt(p + vec2(0.0, e), halfSize) - distAt(p - vec2(0.0, e), halfSize));
    float l = length(g);
    return l > 1e-5 ? g / l : vec2(0.0, 1.0);
}

// ---- sampling ----
vec2 toUv(vec2 px) {
    return clamp(screenRect.xy + (px / itemSize) * screenRect.zw, vec2(0.001), vec2(0.999));
}

// The backdrop at `px`, frosted by f (0 = as captured, 1 = fully blurred).
vec3 sampleBackdrop(vec2 px, float f) {
    vec2 uv = toUv(px);
    vec3 sharp = f < 0.999 ? texture(backdrop, uv).rgb : vec3(0.0);
    vec3 soft = f > 0.001 ? texture(blurred, uv).rgb : vec3(0.0);
    return mix(sharp, soft, clamp(f, 0.0, 1.0));
}

float luma(vec3 c) { return dot(c, vec3(0.2126, 0.7152, 0.0722)); }

// Sideways shift per unit depth of a vertical ray refracted by a surface
// tilted by angle a (sin a given), for refractive index `n`.
float lensShift(float sinA, float n) {
    float a = asin(clamp(sinA, 0.0, 1.0));
    float b = asin(clamp(sinA / max(n, 1.0001), 0.0, 1.0));
    return tan(a - b);
}

void main() {
    vec2 px = qt_TexCoord0 * itemSize;
    vec2 halfSize = itemSize * 0.5;
    vec2 p = px - halfSize;

    float d = distAt(p, halfSize);
    float aa = max(fwidth(d), 0.75);
    float coverage = clamp(0.5 - d / aa, 0.0, 1.0);   // antialiased edge
    if (coverage <= 0.0) { fragColor = vec4(0.0); return; }

    float inset = max(-d, 0.0);                        // px in from the edge
    vec2 outward = gradAt(p, halfSize);
    float grow = clamp(materialize, 0.0, 1.0);

    // ---- surface: the squircle dome over the bevel ----
    const float k = 3.0;
    float b = max(bezel, 1.0);
    float t = clamp(inset / b, 0.0, 1.0);              // 0 at the edge, 1 on the plateau
    float u = 1.0 - t;
    float dome = pow(max(1.0 - pow(u, k), 1e-4), 1.0 / k);
    float slope = pow(u, k - 1.0) * pow(max(1.0 - pow(u, k), 1e-4), 1.0 / k - 1.0);
    slope = min(slope * thickness, 14.0);              // clamped at the lip
    float sinA = slope / sqrt(1.0 + slope * slope);
    float cosA = 1.0 / sqrt(1.0 + slope * slope);      // N · V for a view straight down
    vec3 normal = normalize(vec3(outward * sinA, cosA));

    // ---- light ----
    vec3 V = vec3(0.0, 0.0, 1.0);
    vec3 L = normalize(vec3((light * itemSize - px) / max(itemSize.x, itemSize.y) * 1.4, 0.85));
    vec3 H = normalize(L + V);
    float NdotL = clamp(dot(normal, L), 0.0, 1.0);
    float NdotV = clamp(dot(normal, V), 0.0, 1.0);
    float NdotH = clamp(dot(normal, H), 0.0, 1.0);

    // ---- Fresnel (Schlick) ----
    float f0 = pow((ior - 1.0) / (ior + 1.0), 2.0);
    float F = clamp(f0 + (1.0 - f0) * pow(1.0 - NdotV, 5.0), 0.0, 1.0);

    // ---- lensing (Snell) ----
    float maxShift = max(lensShift(0.9999, max(ior, 1.01)), 1e-3);
    float reach = refraction * grow / maxShift;
    vec2 inward = -outward;
    float split = 0.045 * dispersion;
    // Frost rises toward the middle, and with roughness.
    float frost = clamp(1.0 - clarity * pow(1.0 - t, 1.5)
                        + roughness * (0.2 + 0.8 * (1.0 - t)), 0.0, 1.0);
    vec3 lens;
    lens.r = sampleBackdrop(px + inward * reach * lensShift(sinA, max(ior - split, 1.01)), frost).r;
    lens.g = sampleBackdrop(px + inward * reach * lensShift(sinA, ior), frost).g;
    lens.b = sampleBackdrop(px + inward * reach * lensShift(sinA, ior + split), frost).b;
    // A lens gathers light: a touch brighter, and more saturated (vibrancy).
    lens = mix(vec3(luma(lens)), lens, 1.18) * exposure * (1.0 + 0.05 * (1.0 - t));

    // ---- absorption (Beer-Lambert): longest path where the bevel is steepest ----
    vec3 sigma = max(-log(clamp(tint.rgb, vec3(0.05), vec3(1.0))), vec3(0.0)) * absorption;
    lens *= exp(-sigma * thickness * 2.0 * (1.0 - dome));

    // ---- vibrancy: blend the bent picture with the frosted one ----
    vec3 frosted = sampleBackdrop(px, 1.0);
    vec3 darkened = min(lens, frosted);
    vec3 lightened = max(lens, frosted);
    vec3 material = darkened * 0.10 + lightened * 0.24 + lens * 0.66;
    material = mix(material, frosted, 0.15);

    // The lensed band covers the live blur near the edge and hands over to it.
    float band = (1.0 - smoothstep(0.0, 1.0, t)) * rimOpacity * grow;

    // ---- adaptive tint: raise it just enough that text keeps its contrast ----
    float lb = luma(texture(blurred, toUv(px)).rgb) * exposure;
    float tintLuma = luma(tint.rgb);
    float need;
    if (dark < 0.5) {
        float target = mix(0.60, 0.74, contrast);
        need = lb < target ? (target - lb) / max(tintLuma - lb, 0.05) : 0.0;
    } else {
        float target = mix(0.40, 0.28, contrast);
        need = lb > target ? (lb - target) / max(lb - tintLuma, 0.05) : 0.0;
    }
    float baseTint = tint.a + contrast * 0.12;
    float tintA = clamp(max(baseTint, mix(baseTint, need, adapt)), 0.0, 0.92);

    // Premultiplied result over the compositor's live blur C:
    //   screen = tint over mix(C, lens, band)
    vec3 rgb = tintA * tint.rgb + (1.0 - tintA) * band * material;
    float alpha = tintA + band - tintA * band;

    // ---- bevel shading ----
    // Just inside the bright lip the curved band turned away from the light
    // falls into a soft shade, strongest along the bottom.
    vec2 toKey = light * itemSize - px;
    float away = max(-dot(outward, toKey / max(length(toKey), 1e-3)), 0.0);
    float bandIn = smoothstep(0.8, 2.5, inset) * (1.0 - smoothstep(3.0, max(b * 0.55, 6.0), inset));
    float shade = bandIn * (0.25 + 0.75 * away) * mix(0.13, 0.20, dark) * grow;
    rgb *= 1.0 - shade;
    alpha += shade * (1.0 - alpha);

    // ---- specular (GGX) + Fresnel rim sheen ----
    float a = max(roughness * roughness, 0.02);
    float a2 = a * a;
    float dd = NdotH * NdotH * (a2 - 1.0) + 1.0;
    float D = a2 / (PI * dd * dd);
    float spec = min(D * F * specular * NdotL, 2.0);

    float lip = 1.0 - smoothstep(0.6, 2.2, inset);                    // crisp ~2px line
    float sky = (1.0 - qt_TexCoord0.y) * mix(0.06, 0.03, dark);
    float sheen = lip * (0.25 * NdotL + 0.55 * F * fresnel) + spec * 0.5 + sky * F * fresnel;
    sheen *= rimLight * grow * mix(1.0, 0.75, dark);

    // Pressed glass lights up from within, starting under the pointer.
    if (press.z > 0.001) {
        vec2 dp = (qt_TexCoord0 - press.xy) * itemSize / max(itemSize.x, itemSize.y);
        float reachG = 0.25 + 0.9 * press.z;
        sheen += press.z * 0.22 * exp(-dot(dp, dp) / (reachG * reachG * 0.5));
    }

    // ---- caustic: light gathered through the bottom edge ----
    float caus = exp(-pow((inset - b * 0.22) / (b * 0.22), 2.0)) * max(-outward.y, 0.0);
    rgb += vec3(1.0, 0.94, 0.84) * caus * caustic * (0.3 + 0.7 * NdotL) * grow;

    rgb += vec3(sheen);
    alpha = clamp(alpha + sheen, 0.0, 1.0);

    float o = coverage * qt_Opacity;
    fragColor = vec4(rgb * o, alpha * o);
}
