#version 460 core

// The header veil's blur mask (ScrollBlurVeil). Runs as the OUTER filter of
// ImageFilter.compose(inner: blur(14)), so its input is the backdrop already
// blurred by Impeller's own (downsampled, alias-free) Gaussian. It scales that
// image's alpha by a smooth mask: full strength down to u_rampStart of the
// veil's height, easing to 0 at its bottom edge. BackdropFilter's srcOver
// then crossfades blurred over sharp: `blur(14px)` masked
// from 55 % to transparent, with no band edges.

#include <flutter/runtime_effect.glsl>

precision highp float;

uniform vec2 u_size;        // set by the engine: input texture size (px)
uniform float u_width;      // veil width, logical px (texture px = logical * u_size.x / u_width)
uniform float u_top;        // veil top in the texture, logical px
uniform float u_height;     // veil height, logical px
uniform float u_rampStart;  // fraction of the height where the mask starts to fall
uniform float u_mix;        // veil progress 0..1
uniform float u_debug;      // 1: show the mask as red on the left half

uniform sampler2D u_texture;

out vec4 frag_color;

void main() {
  // FlutterFragCoord is top-down on every backend; only the texture is stored
  // bottom-up on GLES, so the flip applies to the sampling coordinate alone.
  vec2 frag = FlutterFragCoord().xy;
  vec2 uv = frag / u_size;
#ifdef IMPELLER_TARGET_OPENGLES
  uv.y = 1.0 - uv.y;
#endif
  float scale = u_size.x / u_width;
  float t = clamp((frag.y / scale - u_top) / u_height, 0.0, 1.0);
  float mask = (1.0 - smoothstep(u_rampStart, 1.0, t)) * u_mix;

  if (u_debug > 0.5 && uv.x < 0.5) {
    frag_color = vec4(mask, 0.0, 0.0, 1.0);
    return;
  }
  // Premultiplied: scaling all four channels fades the blurred pixel out.
  frag_color = texture(u_texture, uv) * mask;
}
