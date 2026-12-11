// Minimal shader reproducing the MonoGame Vulkan (DesktopVK) sampler slot underflow bug:
// In the #else (SM 6.0 / Vulkan) branch, Texture2D and SamplerState are declared without explicit
// `: register(t0)` / `: register(s0)`. DXC assigns Binding 0 via `-auto-binding-space 1` without
// applying `-fvk-t-shift 32 all` / `-fvk-s-shift 32 all`, and VulkanShaderProfile subtracts 32 ->
// (byte)(-32) = 0xE0 (224), causing IndexOutOfRangeException in TextureCollection.set_Item at runtime.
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
