# MonoGame DesktopVK Shader-Sampler-Bug: Reproduktion, Workaround und eigentliche Lösung

Stand: 2026-12-11 | MonoGame `3.8.7-preview.1` (ebenfalls nachvollzogen unter `3.8.6.1`) | Plattformen: `DesktopGL`, `DesktopGL4`, `DesktopVK`

## 1. Das Problem in diesem Projekt (Commit `e111659`)

Dieses Minimalprojekt erstellt per `dotnet new monogame -n MinimalVulkanShaderBugSample -P gl vk gl4` eine 2×2-Farbtextur (`ColorMap`), bindet sie über `Effect.Parameters["ColorMap"].SetValue(_texture)` und zeichnet ein Quad mit `Content/Assets/Shaders/SampleTexture.fx`.

* **`DesktopGL` und `DesktopGL4`:** Bauen und laufen fehlerfrei.
* **`DesktopVK` (Vulkan):** Baut **ohne Warnung oder Fehler**, stürzt aber beim ersten Frame in `pass.Apply()` mit einer `IndexOutOfRangeException` ab:

```text
Unhandled exception. System.IndexOutOfRangeException: Index was outside the bounds of the array.
   at Microsoft.Xna.Framework.Graphics.TextureCollection.set_Item(Int32 index, Texture value)
   at Microsoft.Xna.Framework.Graphics.EffectPass.SetShaderSamplers(Shader shader, TextureCollection textures, SamplerStateCollection samplerStates)
   at Microsoft.Xna.Framework.Graphics.EffectPass.Apply()
   at MinimalVulkanShaderBugSample.Game1.Draw(GameTime gameTime)
```

### Technische Ursache

In Commit `e111659` enthielt `Content/Assets/Shaders/SampleTexture.fx` im `#else`-Zweig (`vs_6_0` / `ps_6_0` für Vulkan) folgende Deklaration **ohne** explizite Register:

```hlsl
Texture2D ColorMap;
SamplerState ColorMapSampler;
```

Beim Kompilieren für `DesktopVK` passiert in `MonoGame.Effect.VulkanShaderProfile.CreateShader` (`MonoGame.Framework.Content.Pipeline.dll`) Folgendes:

1. `VulkanShaderProfile` startet `DXC` für den Pixel-Shader mit:
   `-spirv -fvk-use-dx-layout -fspv-reflect -auto-binding-space 1 -fvk-t-shift 32 all -fvk-s-shift 32 all -T ps_6_0`
2. In `DXC` verschieben `-fvk-t-shift 32 all` und `-fvk-s-shift 32 all` ausschließlich Ressourcen mit **explizitem** `: register(t#)` bzw. `: register(s#)`.
3. Da `: register(...)` fehlt, vergibt `DXC` über `-auto-binding-space 1` automatische Vulkan-Bindings ab `0` (`ColorMap` = `0`, `ColorMapSampler` = `1`) **ohne** `+32`-Verschiebung.
4. `VulkanShaderProfile.CreateShader` rechnet anschließend jedoch ungeprüft:
   ```csharp
   samplerSlot = (int)samplerVariable.BindingSlot.GetValueOrDefault() - 32; // 1 - 32 = -31 -> 0xE1 (225)
   textureSlot = (int)imageVariable.BindingSlot.GetValueOrDefault() - 32;   // 0 - 32 = -32 -> 0xE0 (224)
   ```
5. Beim Serialisieren der MGFX-Datei (Profil `0x50`) als `byte` läuft `-32` still zu **`0xE0` (224)** über.
6. Zur Laufzeit liest `Shader..ctor` `textureSlot = 224` und `EffectPass.SetShaderSamplers` versucht `textures[224] = texture`. Da `TextureCollection._textures` nur `MaxTextureSlots` (typisch `16`) groß ist, folgt sofort die `IndexOutOfRangeException`.

---

## 2. Der Fix im Shader-Code (Commit `d58a69e`)

Im Shader-Fix-Commit `d58a69e` wurde `Content/Assets/Shaders/SampleTexture.fx` so angepasst, dass Textur und Sampler im `#else`-Zweig (`vs_6_0` / `ps_6_0`) explizite Register erhalten:

```hlsl
#if OPENGL
    ...
    #define DECLARE_TEXTURE(name, slot) Texture2D name; sampler2D name##Sampler = sampler_state { Texture = <name>; MinFilter = Point; MagFilter = Point; AddressU = Clamp; AddressV = Clamp; }
#else
    ...
    #define DECLARE_TEXTURE(name, slot) Texture2D name : register(t##slot); SamplerState name##Sampler : register(s##slot)
#endif

DECLARE_TEXTURE(ColorMap, 0);
```

Dadurch wendet `DXC` die Flags `-fvk-t-shift 32 all` und `-fvk-s-shift 32 all` korrekt an (`BindingSlot = 32`), `VulkanShaderProfile` berechnet `32 - 32 = 0` (`textureSlot = 0`, `samplerSlot = 0`), und alle drei Plattformen (`DesktopGL`, `DesktopGL4`, `DesktopVK`) bauen und laufen fehlerfrei.

---

## 3. Was die eigentliche Lösung in MonoGame sein sollte

Die Änderung im HLSL-Shader (`d58a69e`) ist aus Nutzersicht ein **Workaround** (entspricht dem Muster der eingebauten MonoGame-Shader über `DECLARE_TEXTURE` in `Macros.fxh`). Die eigentliche Ursache liegt in `MonoGame.Framework.Content.Pipeline` (`VulkanShaderProfile.CreateShader`), weil eine gültige HLSL-Deklaration ohne `: register(...)` still eine defekte `.xnb`-Datei erzeugt.

Für einen sauberen Fix in MonoGame gibt es zwei sinnvolle Wege:

1. **Saubere Unterstützung von Auto-Bindings in `VulkanShaderProfile` (bevorzugt):**
   * Entweder in `VulkanShaderProfile` erkennen, ob eine SPIR-V-Ressource tatsächlich im verschobenen Registerbereich (`>= 32`) liegt (bzw. das HLSL-/DXC-Binding-Modell so vereinheitlichen, dass ungebundene Ressourcen vor dem Shift auf freie `t#`/`s#`-Register gemappt werden oder DXC per Pass/Reflection konsistent über `32` hinaus bindet), statt blind `BindingSlot - 32` zu rechnen.
   * Wenn ein Shader z. B. gemischte oder automatische Bindings verwendet, darf die Slot-Zuweisung niemals negativ werden oder auf denselben Slot kollidieren.
2. **Mindestens eine harte Build-Prüfung (Guardrail) in `VulkanShaderProfile`:**
   * Falls MonoGame explizite `: register(t#)` / `: register(s#)` unter Vulkan zwingend voraussetzt, muss `VulkanShaderProfile.CreateShader` bei `BindingSlot < 32` (oder nach der Subtraktion `< 0` bzw. `>= MaxSlots`) sofort eine `ShaderCompilerException` mit klarer Fehlermeldung werfen (z. B. *"Vulkan shaders require explicit `: register(tN)` / `: register(sN)` bindings for textures and samplers"*), statt still `(byte)(-32) = 224` in die `.xnb`-Datei zu schreiben.
