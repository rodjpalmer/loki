#!/bin/sh
# Compiles every .vert and .frag in a folder to SPIR-V (.vert.spv, .frag.spv)
# for sdl:gpu. Needs glslc or glslangValidator (Vulkan SDK, or your package
# manager's glslang / shaderc).
#   tools/shaders/compile.sh examples/3d/assets/shaders
dir="${1:-.}"
if command -v glslc >/dev/null 2>&1; then tool=glslc
elif command -v glslangValidator >/dev/null 2>&1; then tool=glslangValidator
else echo "compile: neither glslc nor glslangValidator is installed" >&2; exit 1
fi
failed=0
for f in "$dir"/*.vert "$dir"/*.frag; do
    [ -e "$f" ] || continue
    if [ "$tool" = glslc ]; then glslc "$f" -o "$f.spv"
    else glslangValidator -V --target-env vulkan1.0 -o "$f.spv" "$f" >/dev/null
    fi && echo "ok     $f.spv" || { echo "FAILED $f"; failed=1; }
done
exit $failed
