# Quickshell shaders

Qt Quick loads compiled `.qsb` files. The compiled files are checked in so a live Quickshell reload does not need a shader compiler. After editing a shader, regenerate its `.qsb` with Qt's `qsb` tool (`kdePackages.qtshadertools` in Nix):

```sh
for shader in home/profiles/quickshell/shaders/*.frag; do
    qsb --qt6 --output "$shader.qsb" "$shader"
done
```
