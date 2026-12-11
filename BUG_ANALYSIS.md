# MonoGame DesktopVK Shader Sampler Bug: Reproduction, Workaround, and Proper Fix

As of: 2026-12-11 | MonoGame `3.8.7-preview.1` (also reproduced on `3.8.6.1`) | Platforms: `DesktopGL`, `DesktopGL4`, `DesktopVK`

## 1. The Problem in This Project (Commit `e111659`)

This minimal sample created via `dotnet new monogame -n MinimalVulkanShaderBugSample -P gl vk gl4` creates a 2×2 color texture (`ColorMap`), binds it through `Effect.Parameters["ColorMap"].SetValue(_texture)`, and draws a quad using `Content/Assets/Shaders/SampleTexture.fx`.

* **`DesktopGL` and `DesktopGL4`:** Build and run cleanly.
* **`DesktopVK` (Vulkan):** Builds **without any warning or error**, but crashes on the very first frame inside `pass.Apply()` with an `IndexOutOfRangeException`:

```text
Unhandled exception. System.IndexOutOfRangeException: Index was outside the bounds of the array.
   at Microsoft.Xna.Framework.Graphics.TextureCollection.set_Item(Int32 index, Texture value)
   at Microsoft.Xna.Framework.Graphics.EffectPass.SetShaderSamplers(Shader shader, TextureCollection textures, SamplerStateCollection samplerStates)
   at Microsoft.Xna.Framework.Graphics.EffectPass.Apply()
   at MinimalVulkanShaderBugSample.Game1.Draw(GameTime gameTime)
```

### Technical Root Cause

In commit `e111659`, the `#else` (`vs_6_0` / `ps_6_0` for Vulkan) branch in `Content/Assets/Shaders/SampleTexture.fx` declared the texture and sampler **without** explicit register annotations:

```hlsl
Texture2D ColorMap;
SamplerState ColorMapSampler;
```

When compiling for `DesktopVK`, `MonoGame.Effect.VulkanShaderProfile.CreateShader` (`MonoGame.Framework.Content.Pipeline.dll`) does the following:

1. `VulkanShaderProfile` invokes `DXC` for the pixel shader with:
   `-spirv -fvk-use-dx-layout -fspv-reflect -auto-binding-space 1 -fvk-t-shift 32 all -fvk-s-shift 32 all -T ps_6_0`
2. In `DXC`, `-fvk-t-shift 32 all` and `-fvk-s-shift 32 all` only shift resources that have **explicit** `: register(t#)` / `: register(s#)` bindings.
3. Because `: register(...)` is omitted, `DXC`'s `-auto-binding-space 1` assigns sequential Vulkan bindings starting at `0` (`ColorMap` = `0`, `ColorMapSampler` = `1`) **without** applying the `+32` shift.
4. `VulkanShaderProfile.CreateShader` then unconditionally computes:
   ```csharp
   samplerSlot = (int)samplerVariable.BindingSlot.GetValueOrDefault() - 32; // 1 - 32 = -31 -> 0xE1 (225)
   textureSlot = (int)imageVariable.BindingSlot.GetValueOrDefault() - 32;   // 0 - 32 = -32 -> 0xE0 (224)
   ```
5. When serializing the MGFX binary (profile `0x50`) as a `byte`, `-32` silently underflows to **`0xE0` (224)**.
6. At runtime, `Shader..ctor` reads `textureSlot = 224`, and `EffectPass.SetShaderSamplers` executes `textures[224] = texture`. Since `TextureCollection._textures` only has `MaxTextureSlots` entries (typically `16`), indexing `224` immediately throws `IndexOutOfRangeException`.

---

## 2. The Fix in Shader Code (Commit `d58a69e`)

In commit `d58a69e`, `Content/Assets/Shaders/SampleTexture.fx` was updated so that the texture and sampler in the `#else` (`vs_6_0` / `ps_6_0`) branch declare explicit registers:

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

With explicit registers, `DXC` applies `-fvk-t-shift 32 all` and `-fvk-s-shift 32 all` (`BindingSlot = 32`), `VulkanShaderProfile` computes `32 - 32 = 0` (`textureSlot = 0`, `samplerSlot = 0`), and all three platforms (`DesktopGL`, `DesktopGL4`, `DesktopVK`) build and run without errors.

---

## 3. What the Proper Upstream Solution in MonoGame Should Be

From a user's perspective, adding explicit `: register(tN)` / `: register(sN)` in HLSL (`d58a69e`) is a **workaround** (matching what MonoGame's own built-in shaders do via `DECLARE_TEXTURE` in `Macros.fxh`). The underlying issue is in `MonoGame.Framework.Content.Pipeline` (`VulkanShaderProfile.CreateShader`), because valid HLSL without `: register(...)` silently produces a corrupted `.xnb` file at build time.

A proper upstream fix in MonoGame should take one of two approaches:

1. **Properly support auto-assigned bindings in `VulkanShaderProfile` (preferred):**
   * Either map auto-bound resources consistently to non-colliding `t#`/`s#` slots (e.g., via reflection/SPIR-V binding assignment or checking whether a resource was shifted into the `>= 32` range vs. auto-assigned starting at `0`) instead of blindly subtracting `32` from every `BindingSlot`.
   * Ensure `textureSlot` and `samplerSlot` are derived from a unified, valid slot range that matches what the Vulkan runtime (`libmgruntime`) binds in the descriptor set.
2. **At minimum, fail fast at compile time in `VulkanShaderProfile`:**
   * If MonoGame intentionally requires explicit `: register(t#)` / `: register(s#)` bindings on Vulkan, `VulkanShaderProfile.CreateShader` should validate `BindingSlot >= 32` (and valid slot bounds) and throw a clear `ShaderCompilerException` (e.g. *"Vulkan shaders require explicit `: register(tN)` / `: register(sN)` bindings for textures and samplers"*) instead of silently writing `(byte)(-32) = 224` into the `.xnb` asset.
