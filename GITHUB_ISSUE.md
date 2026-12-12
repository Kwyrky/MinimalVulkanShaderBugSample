# GitHub Issue Draft

Copy the sections below into the MonoGame GitHub issue form.

Suggested Title: `[DesktopVK] Shader sampler slot byte underflow (0xE0 / 224) in VulkanShaderProfile causes IndexOutOfRangeException when Texture2D/SamplerState omit explicit register()`

---

## Description

When building an HLSL effect (`.fx`) for `DesktopVK` (`vs_6_0` / `ps_6_0`) that declares a `Texture2D` and `SamplerState` without explicit `: register(tN)` / `: register(sN)` annotations, `MonoGame.Framework.Content.Pipeline` (`VulkanShaderProfile.CreateShader`) compiles the shader without any error or warning, but writes wrapped negative slot indices (`-32` stored as `byte` = `0xE0` = `224`) into the `.xnb` file.

At runtime on `DesktopVK`, the very first draw call that applies the shader crashes with `System.IndexOutOfRangeException` inside `TextureCollection.set_Item(Int32 index, Texture value)` because `EffectPass.SetShaderSamplers` attempts to index `TextureCollection._textures[224]`.

`DesktopGL` and `DesktopGL4` build and run the exact same shader without issue.

### Technical details observed

In `MonoGame.Framework.Content.Pipeline.dll` (tested on `3.8.7-preview.1` and `3.8.6.1`), `MonoGame.Effect.VulkanShaderProfile.CreateShader`:

1. Invokes `DXC` for pixel shaders with:
   `-spirv -fvk-use-dx-layout -fspv-reflect -auto-binding-space 1 -fvk-t-shift 32 all -fvk-s-shift 32 all -T ps_6_0`
2. In `DXC`, `-fvk-t-shift 32 all` and `-fvk-s-shift 32 all` only shift resources that have explicit `: register(t#)` / `: register(s#)` bindings. Without them, `-auto-binding-space 1` assigns sequential bindings starting at `0` (`0`, `1`, ...) without the `+32` offset.
3. `VulkanShaderProfile.CreateShader` then unconditionally computes:
   ```csharp
   samplerSlot = (int)samplerVariable.BindingSlot.GetValueOrDefault() - 32;
   textureSlot = (int)imageVariable.BindingSlot.GetValueOrDefault() - 32;
   ```
4. With `BindingSlot = 0` and `1`, this evaluates to `-32` and `-31` without any bounds check, which serializes as `byte` `0xE0` (`224`) and `0xE1` (`225`) in the MGFX (`0x50`) `.xnb` output.

## Steps to reproduce

1. Create a new MonoGame project targeting `gl`, `gl4`, and `vk` using MonoGame `3.8.7-preview.1`:

```sh
dotnet new monogame -n MinimalVulkanShaderBugSample -P gl vk gl4
```

2. Add `Content/Assets/Shaders/SampleTexture.fx` with a `Texture2D` and `SamplerState` declared without explicit `: register(tN)` / `: register(sN)` in the SM 6.0 / Vulkan (`#else`) branch:

```hlsl
#if OPENGL
    #define SV_POSITION POSITION
    #define VS_SHADERMODEL vs_3_0
    #define PS_SHADERMODEL ps_3_0
    #define TARGET0 COLOR0
    #define DECLARE_SAMPLER(name) sampler2D name##Sampler = sampler_state { Texture = <name>; MinFilter = Point; MagFilter = Point; AddressU = Clamp; AddressV = Clamp; };
    #define SAMPLE(name, uv) tex2D(name##Sampler, uv)
#else
    #define VS_SHADERMODEL vs_6_0
    #define PS_SHADERMODEL ps_6_0
    #define TARGET0 SV_TARGET0
    #define DECLARE_SAMPLER(name) SamplerState name##Sampler;
    #define SAMPLE(name, uv) name.SampleLevel(name##Sampler, uv, 0)
#endif

Texture2D ColorMap;
DECLARE_SAMPLER(ColorMap)

struct VSInput
{
    float4 Position : POSITION0;
    float2 TexCoord : TEXCOORD0;
};

struct VSOutput
{
    float4 Position : SV_POSITION;
    float2 TexCoord : TEXCOORD0;
};

VSOutput MainVS(VSInput input)
{
    VSOutput output;
    output.Position = input.Position;
    output.TexCoord = input.TexCoord;
    return output;
}

float4 MainPS(VSOutput input) : TARGET0
{
    return SAMPLE(ColorMap, input.TexCoord);
}

technique SampleTexture
{
    pass P0
    {
        VertexShader = compile VS_SHADERMODEL MainVS();
        PixelShader = compile PS_SHADERMODEL MainPS();
    }
}
```

3. Register `content.Include<WildcardRule>("Shaders/*.fx");` in `Content/Builder/Builder.cs`.

4. In `Source/Game1.cs`, load `Shaders/SampleTexture`, create a 2×2 `Texture2D`, bind it to `_effect.Parameters["ColorMap"]`, and draw a quad:

```csharp
protected override void LoadContent()
{
    _effect = Content.Load<Effect>("Shaders/SampleTexture");
    _texture = new Texture2D(GraphicsDevice, 2, 2);
    _texture.SetData(new[]
    {
        Color.OrangeRed, Color.Gold,
        Color.DeepSkyBlue, Color.LimeGreen
    });
}

protected override void Draw(GameTime gameTime)
{
    GraphicsDevice.Clear(Color.CornflowerBlue);

    GraphicsDevice.BlendState = BlendState.Opaque;
    GraphicsDevice.DepthStencilState = DepthStencilState.None;
    GraphicsDevice.RasterizerState = RasterizerState.CullNone;
    GraphicsDevice.SamplerStates[0] = SamplerState.PointClamp;

    _effect.Parameters["ColorMap"].SetValue(_texture);

    foreach (EffectPass pass in _effect.CurrentTechnique.Passes)
    {
        pass.Apply();
        GraphicsDevice.DrawUserPrimitives(PrimitiveType.TriangleStrip, _quad, 0, 2);
    }

    base.Draw(gameTime);
}
```

5. Build and run across platforms:

```sh
dotnet build MinimalVulkanShaderBugSample.sln
dotnet run --project Platforms/DesktopGL/MinimalVulkanShaderBugSample.DesktopGL.csproj
dotnet run --project Platforms/DesktopGL4/MinimalVulkanShaderBugSample.DesktopGL4.csproj
dotnet run --project Platforms/DesktopVK/MinimalVulkanShaderBugSample.DesktopVK.csproj
```

6. **Workaround verification:** Changing the `#else` macro to explicit registers fixes `DesktopVK`:

```hlsl
Texture2D ColorMap : register(t0);
SamplerState ColorMapSampler : register(s0);
```

With explicit `: register(t0)` / `: register(s0)`, `SampleTexture.xnb` encodes `textureSlot = 0x00` (`0`) and `samplerSlot = 0x00` (`0`), and `DesktopVK` builds and runs without crashing.

## Expected behaviour

Either:
- `VulkanShaderProfile` should support auto-assigned bindings without subtracting `32` into negative/wrapped byte values (producing valid slot indices starting at `0`), allowing `DesktopVK` to build and render the textured quad just like `DesktopGL` and `DesktopGL4`; **or**
- If explicit `: register(tN)` / `: register(sN)` annotations are strictly required for Vulkan shaders, `VulkanShaderProfile.CreateShader` should detect `BindingSlot < 32` (or negative/out-of-range slot values) and fail at content build time with a clear `ShaderCompilerException` rather than silently emitting corrupted `.xnb` metadata (`0xE0` / `224`).

## Resulting behaviour

`DesktopGL` and `DesktopGL4` build and run cleanly.

`DesktopVK` builds with `0 Warning(s)` and `0 Error(s)`, emitting `textureSlot = 0xE0` (`224`) and `samplerSlot = 0xE1` (`225`) in `SampleTexture.xnb`, and crashes on the first frame inside `EffectPass.Apply()`:

```text
Unhandled exception. System.IndexOutOfRangeException: Index was outside the bounds of the array.
   at Microsoft.Xna.Framework.Graphics.TextureCollection.set_Item(Int32 index, Texture value)
   at Microsoft.Xna.Framework.Graphics.EffectPass.SetShaderSamplers(Shader shader, TextureCollection textures, SamplerStateCollection samplerStates)
   at Microsoft.Xna.Framework.Graphics.EffectPass.Apply()
   at MinimalVulkanShaderBugSample.Game1.Draw(GameTime gameTime)
   at Microsoft.Xna.Framework.Game.DoDraw(GameTime gameTime)
   at Microsoft.Xna.Framework.Game.Tick()
   at Microsoft.Xna.Framework.NativeGamePlatform.RunLoop()
   at Program.<Main>$(String[] args)
```

### Environment
* MonoGame: `3.8.7-preview.1` (also reproduced on `3.8.6.1`)
* .NET SDK: `10.0`
* OS / GPU: Linux x64, Intel(R) Iris(R) Xe Graphics (TGL GT2)
