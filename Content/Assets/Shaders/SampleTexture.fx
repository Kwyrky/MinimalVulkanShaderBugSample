// Fix for MonoGame Vulkan (DesktopVK) sampler slot underflow bug:
// In the #else (SM 6.0 / Vulkan) branch, Texture2D and SamplerState must declare explicit
// `: register(tN)` / `: register(sN)` so DXC's `-fvk-t-shift 32 all` / `-fvk-s-shift 32 all`
// shifts them to Binding 32+ and VulkanShaderProfile's `BindingSlot - 32` produces 0+ instead of 224 (0xE0).
#if OPENGL
    #define SV_POSITION POSITION
    #define VS_SHADERMODEL vs_3_0
    #define PS_SHADERMODEL ps_3_0
    #define TARGET0 COLOR0
    #define DECLARE_TEXTURE(name, slot) Texture2D name; sampler2D name##Sampler = sampler_state { Texture = <name>; MinFilter = Point; MagFilter = Point; AddressU = Clamp; AddressV = Clamp; }
    #define SAMPLE(name, uv) tex2D(name##Sampler, uv)
#else
    #define VS_SHADERMODEL vs_6_0
    #define PS_SHADERMODEL ps_6_0
    #define TARGET0 SV_TARGET0
    #define DECLARE_TEXTURE(name, slot) Texture2D name : register(t##slot); SamplerState name##Sampler : register(s##slot)
    #define SAMPLE(name, uv) name.SampleLevel(name##Sampler, uv, 0)
#endif

DECLARE_TEXTURE(ColorMap, 0);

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
