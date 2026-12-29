# Каштан

Из `Nora_desktop` с Blender 5.3.1 и общим `Tools/pet_studio.py`:

```sh
BLENDER="$HOME/Applications/Blender.app/Contents/MacOS/Blender"
mkdir -p build/Chestnut
"$BLENDER" --background --factory-startup --python-exit-code 1 --python Tools/Chestnut/build_chestnut.py -- build/Chestnut
node Tests/Chestnut/main.mjs build/Chestnut
cp build/Chestnut/Chestnut.glb build/Chestnut/Chestnut.png Resources/Pet3D/models/
cp build/Chestnut/clips.json Tools/Chestnut/
node Tests/Chestnut/main.mjs
```

60 кадров/с. Первый кадр `Idle` используется для прозрачного PNG 1536×1536. Уникальные клипы: `Curl_Ball`, `Unroll`.
