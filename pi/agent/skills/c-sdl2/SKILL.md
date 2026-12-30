---
name: c-sdl2
description: Build, link, and headlessly verify C + SDL2 applications with a Makefile. Use when writing or debugging C code that uses SDL2, SDL_Renderer, or PPM framebuffer dumps.
---

# C + SDL2 + Makefile Guide

## Makefile Rules

- Target and variable lines start at column 1 with NO leading whitespace.
- ONLY recipe lines under a target start with a single literal TAB character (never spaces).
- Minimal working template:

```makefile
cube: main.c
	gcc -Wall -Wextra $(shell pkg-config --cflags sdl2) main.c -o cube $(shell pkg-config --libs sdl2) -lm

clean:
	rm -f cube *.ppm
```

## Exact SDL2 APIs (Avoid Common Mistakes)

- Include `#include <SDL.h>` (not `<SDL2/SDL.h>` when using `pkg-config --cflags sdl2`).
- Renderer that works both interactively and under `SDL_VIDEODRIVER=dummy`:
  ```c
  SDL_Renderer *ren = SDL_CreateRenderer(win, -1, SDL_RENDERER_SOFTWARE);
  ```
- Perspective projection for a unit cube (`-1..1`) in a 640x480 window (keep base `const float vertices[8][3]` immutable and project into separate `int sx[8], sy[8]` each frame — never overwrite base vertices in-place):
  ```c
  float scale = 300.0f / (z + 4.0f);
  sx[i] = 320 + (int)(x * scale);
  sy[i] = 240 - (int)(y * scale);
  ```
- Reading RGB24 pixels (5 arguments — call BEFORE `SDL_RenderPresent`, and do NOT allocate `SDL_PixelFormat`):
  ```c
  unsigned char *pixels = malloc(W * H * 3);
  SDL_RenderReadPixels(ren, NULL, SDL_PIXELFORMAT_RGB24, pixels, W * 3);
  FILE *f = fopen(path, "wb");
  fprintf(f, "P6\n%d %d\n255\n", W, H);
  fwrite(pixels, 1, W * H * 3, f);
  fclose(f);
  free(pixels);
  ```

## Verification

Always run builds with English diagnostics and test headless execution with a finite frame count:

```sh
LC_ALL=C make
SDL_VIDEODRIVER=dummy ./cube --frames 5 --dump-ppm /tmp/check.ppm && rm -f /tmp/check.ppm
```
