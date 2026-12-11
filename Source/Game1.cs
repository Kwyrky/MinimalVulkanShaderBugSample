using Microsoft.Xna.Framework;
using Microsoft.Xna.Framework.Graphics;
using Microsoft.Xna.Framework.Input;

namespace MinimalVulkanShaderBugSample;

public class Game1 : Game
{
    private readonly GraphicsDeviceManager _graphics;
    private Effect _effect = null!;
    private Texture2D _texture = null!;

    private readonly VertexPositionTexture[] _quad =
    {
        new(new Vector3(-0.6f,  0.6f, 0f), new Vector2(0f, 0f)),
        new(new Vector3( 0.6f,  0.6f, 0f), new Vector2(1f, 0f)),
        new(new Vector3(-0.6f, -0.6f, 0f), new Vector2(0f, 1f)),
        new(new Vector3( 0.6f, -0.6f, 0f), new Vector2(1f, 1f)),
    };

    public Game1()
    {
        _graphics = new GraphicsDeviceManager(this);
        Content.RootDirectory = "Content";
        IsMouseVisible = true;
    }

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

    protected override void Update(GameTime gameTime)
    {
#if !__IOS__ && !BROWSER
        if (GamePad.GetState(PlayerIndex.One).Buttons.Back == ButtonState.Pressed || Keyboard.GetState().IsKeyDown(Keys.Escape))
            Exit();
#endif
        base.Update(gameTime);
    }

    protected override void Draw(GameTime gameTime)
    {
        GraphicsDevice.Clear(Color.CornflowerBlue);

        GraphicsDevice.BlendState = BlendState.Opaque;
        GraphicsDevice.DepthStencilState = DepthStencilState.None;
        GraphicsDevice.RasterizerState = RasterizerState.CullNone;
        GraphicsDevice.SamplerStates[0] = SamplerState.PointClamp;

        _effect.Parameters["ColorMap"].SetValue(_texture);

        // On DesktopVK (3.8.7-preview.1 / 3.8.6.1), Apply() throws IndexOutOfRangeException
        // in TextureCollection.set_Item because SampleTexture.xnb encodes textureSlot = 224 (0xE0).
        foreach (EffectPass pass in _effect.CurrentTechnique.Passes)
        {
            pass.Apply();
            GraphicsDevice.DrawUserPrimitives(PrimitiveType.TriangleStrip, _quad, 0, 2);
        }

        base.Draw(gameTime);
    }
}
