# INNO MOTION architecture

- Language: Kotlin, native Android Views, minSdk 29. No UI libraries, to save RAM.
- Modules (split as they arrive): project, media, timeline, animation, render, audio, export.
- Renderer (Stage 2+): MediaCodec decodes to SurfaceTexture, OpenGL ES composites each layer.
  Preview and export share this renderer so they match.
- Timeline: tracks of clips with start, duration, source offset, all in microseconds.
  A custom Canvas View draws only the visible range. Undo stores edit commands.
- Keyframes: per property, a sorted list of (time, value, bezier handles). Binary search
  finds the segment, then the bezier gives the eased value. Speed ramps integrate speed over time.
- Effects: one GLSL fragment shader each, with keyframable uniforms, drawn between
  reused framebuffers.
- Export: render frames to a MediaCodec H.264 input surface, mix audio to AAC, mux to MP4,
  save with MediaStore. Resolutions are offered only if the device encoder reports support.
- A15 limits: preview at 540p, proxies for large files, few simultaneous decoders.
