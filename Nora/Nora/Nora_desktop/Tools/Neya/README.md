# Нея

Из Nora_desktop с Blender 5.3.1 и общим Tools/pet_studio.py

```sh
BLENDER="$HOME/Applications/Blender.app/Contents/MacOS/Blender"
mkdir -p build/Neya
"$BLENDER" --background --factory-startup --python-exit-code 1 --python Tools/Neya/build_neya.py -- build/Neya
node Tests/Neya/main.mjs build/Neya
cp build/Neya/Neya.glb build/Neya/Neya.png Resources/Pet3D/models/
cp build/Neya/clips.json Tools/Neya/
node Tests/Neya/main.mjs
```

60 кадров/с. Первый кадр Idle используется для прозрачного PNG. Повороты и шаги заданы в локальных координатах скелета.
