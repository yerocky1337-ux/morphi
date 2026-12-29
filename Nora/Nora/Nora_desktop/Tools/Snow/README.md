# Снежок

Из Nora_desktop с Blender 5.3.1 и общим Tools/pet_studio.py

```sh
BLENDER="$HOME/Applications/Blender.app/Contents/MacOS/Blender"
mkdir -p build/Snow
"$BLENDER" --background --factory-startup --python-exit-code 1 --python Tools/Snow/build_snow.py -- build/Snow
node Tests/Snow/main.mjs build/Snow
cp build/Snow/Snow.glb build/Snow/Snow.png Resources/Pet3D/models/
cp build/Snow/clips.json Tools/Snow/
node Tests/Snow/main.mjs
```

60 кадров/с. Первый кадр Idle используется для прозрачного PNG. Повороты и шаги заданы в локальных координатах скелета.
