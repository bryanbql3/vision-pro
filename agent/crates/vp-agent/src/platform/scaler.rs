//! Lanczos resize of the captured picture on the GPU. The video processor scales bilinearly, which
//! blurs text: the size conversion happens here and it only converts colours afterwards.

use super::gpu::Gpu;
use windows::core::{s, Interface, PCSTR};
use windows::Win32::Graphics::Direct3D::Fxc::{D3DCompile, D3DCOMPILE_OPTIMIZATION_LEVEL3};
use windows::Win32::Graphics::Direct3D::{ID3DBlob, D3D11_PRIMITIVE_TOPOLOGY_TRIANGLELIST};
use windows::Win32::Graphics::Direct3D11::{
    ID3D11Buffer, ID3D11Device, ID3D11DeviceContext, ID3D11PixelShader, ID3D11RenderTargetView,
    ID3D11ShaderResourceView, ID3D11Texture2D, ID3D11VertexShader, D3D11_BIND_CONSTANT_BUFFER,
    D3D11_BIND_RENDER_TARGET, D3D11_BIND_SHADER_RESOURCE, D3D11_BUFFER_DESC,
    D3D11_SUBRESOURCE_DATA, D3D11_TEXTURE2D_DESC, D3D11_USAGE_DEFAULT, D3D11_USAGE_IMMUTABLE,
    D3D11_VIEWPORT,
};
use windows::Win32::Graphics::Dxgi::Common::{
    DXGI_FORMAT, DXGI_FORMAT_B8G8R8A8_UNORM, DXGI_FORMAT_R16G16B16A16_FLOAT, DXGI_SAMPLE_DESC,
};

/// One axis per pass. The kernel widens when shrinking, so thin lines neither vanish nor shimmer.
const SHADER: &str = r"
Texture2D<float4> source : register(t0);
cbuffer Settings : register(b0) { float ratio; int size; int vertical; int unused; };

float4 corner(uint id : SV_VertexID) : SV_Position {
    float2 p = float2((id << 1) & 2, id & 2);
    return float4(p * float2(2, -2) + float2(-1, 1), 0, 1);
}

float kernel(float x) {
    x = abs(x);
    if (x < 1e-4) return 1;
    if (x >= 3) return 0;
    float p = 3.14159265 * x;
    return 3 * sin(p) * sin(p / 3) / (p * p);
}

float4 resize(float4 position : SV_Position) : SV_Target {
    int2 pixel = int2(position.xy);
    float stretch = max(ratio, 1);
    float center = ((vertical ? pixel.y : pixel.x) + 0.5) * ratio - 0.5;
    int first = (int)ceil(center - 3 * stretch), last = (int)floor(center + 3 * stretch);
    float3 sum = 0;
    float total = 0;
    [loop] for (int i = first; i <= last; i++) {
        float weight = kernel((i - center) / stretch);
        int at = clamp(i, 0, size - 1);
        sum += weight * source.Load(int3(vertical ? int2(pixel.x, at) : int2(at, pixel.y), 0)).rgb;
        total += weight;
    }
    return float4(saturate(sum / total), 1);
}
";

struct Pass {
    constants: ID3D11Buffer,
    target: ID3D11RenderTargetView,
    viewport: D3D11_VIEWPORT,
}

pub struct Scaler {
    device: ID3D11Device,
    context: ID3D11DeviceContext,
    vertex: ID3D11VertexShader,
    pixel: ID3D11PixelShader,
    horizontal: Pass,
    vertical: Pass,
    middle: ID3D11ShaderResourceView,
    input: Option<(usize, ID3D11ShaderResourceView)>,
    output: ID3D11Texture2D,
}

unsafe fn compile(entry: PCSTR, target: PCSTR) -> windows::core::Result<Vec<u8>> {
    unsafe {
        let (mut code, mut errors): (Option<ID3DBlob>, Option<ID3DBlob>) = (None, None);
        let compiled = D3DCompile(
            SHADER.as_ptr().cast(),
            SHADER.len(),
            None,
            None,
            None,
            entry,
            target,
            D3DCOMPILE_OPTIMIZATION_LEVEL3,
            0,
            &mut code,
            Some(&mut errors),
        );
        if let (Err(error), Some(text)) = (&compiled, errors) {
            let text = PCSTR(text.GetBufferPointer().cast());
            return Err(windows::core::Error::new(
                error.code(),
                text.to_string().unwrap_or_default(),
            ));
        }
        compiled?;
        let code = code.expect("shader code");
        Ok(std::slice::from_raw_parts(
            code.GetBufferPointer().cast::<u8>(),
            code.GetBufferSize(),
        )
        .to_vec())
    }
}

impl Scaler {
    pub fn new(gpu: &Gpu, from: (u32, u32), to: (u32, u32)) -> windows::core::Result<Scaler> {
        unsafe {
            let device = &gpu.device;
            let code = compile(s!("corner"), s!("vs_5_0"))?;
            let mut vertex = None;
            device.CreateVertexShader(&code, None, Some(&mut vertex))?;
            let code = compile(s!("resize"), s!("ps_5_0"))?;
            let mut pixel = None;
            device.CreatePixelShader(&code, None, Some(&mut pixel))?;

            let texture = |width, height, format: DXGI_FORMAT| {
                let desc = D3D11_TEXTURE2D_DESC {
                    Width: width,
                    Height: height,
                    MipLevels: 1,
                    ArraySize: 1,
                    Format: format,
                    SampleDesc: DXGI_SAMPLE_DESC {
                        Count: 1,
                        Quality: 0,
                    },
                    Usage: D3D11_USAGE_DEFAULT,
                    BindFlags: (D3D11_BIND_RENDER_TARGET.0 | D3D11_BIND_SHADER_RESOURCE.0) as u32,
                    CPUAccessFlags: 0,
                    MiscFlags: 0,
                };
                let mut texture = None;
                device.CreateTexture2D(&desc, None, Some(&mut texture))?;
                Ok::<ID3D11Texture2D, windows::core::Error>(texture.expect("texture"))
            };
            let pass = |target: &ID3D11Texture2D, vertical: bool, from: u32, size: (u32, u32)| {
                let to = if vertical { size.1 } else { size.0 };
                let mut data = [0u8; 16];
                data[..4].copy_from_slice(&(from as f32 / to as f32).to_le_bytes());
                data[4..8].copy_from_slice(&(from as i32).to_le_bytes());
                data[8..12].copy_from_slice(&i32::from(vertical).to_le_bytes());
                let desc = D3D11_BUFFER_DESC {
                    ByteWidth: 16,
                    Usage: D3D11_USAGE_IMMUTABLE,
                    BindFlags: D3D11_BIND_CONSTANT_BUFFER.0 as u32,
                    ..Default::default()
                };
                let initial = D3D11_SUBRESOURCE_DATA {
                    pSysMem: data.as_ptr().cast(),
                    ..Default::default()
                };
                let (mut constants, mut view) = (None, None);
                device.CreateBuffer(&desc, Some(&initial), Some(&mut constants))?;
                device.CreateRenderTargetView(target, None, Some(&mut view))?;
                Ok::<Pass, windows::core::Error>(Pass {
                    constants: constants.expect("constants"),
                    target: view.expect("render target"),
                    viewport: D3D11_VIEWPORT {
                        Width: size.0 as f32,
                        Height: size.1 as f32,
                        MaxDepth: 1.0,
                        ..Default::default()
                    },
                })
            };

            let between = texture(to.0, from.1, DXGI_FORMAT_R16G16B16A16_FLOAT)?;
            let output = texture(to.0, to.1, DXGI_FORMAT_B8G8R8A8_UNORM)?;
            let mut middle = None;
            device.CreateShaderResourceView(&between, None, Some(&mut middle))?;
            Ok(Scaler {
                device: device.clone(),
                context: gpu.context.clone(),
                vertex: vertex.expect("vertex shader"),
                pixel: pixel.expect("pixel shader"),
                horizontal: pass(&between, false, from.0, (to.0, from.1))?,
                vertical: pass(&output, true, from.1, to)?,
                middle: middle.expect("shader view"),
                input: None,
                output,
            })
        }
    }

    pub fn resize(&mut self, source: &ID3D11Texture2D) -> windows::core::Result<&ID3D11Texture2D> {
        unsafe {
            let key = source.as_raw() as usize;
            if self.input.as_ref().map(|(k, _)| *k) != Some(key) {
                let mut view = None;
                self.device
                    .CreateShaderResourceView(source, None, Some(&mut view))?;
                self.input = Some((key, view.expect("shader view")));
            }
            let input = &self.input.as_ref().expect("input").1;
            let context = &self.context;
            context.IASetInputLayout(None);
            context.IASetPrimitiveTopology(D3D11_PRIMITIVE_TOPOLOGY_TRIANGLELIST);
            context.VSSetShader(&self.vertex, None);
            context.PSSetShader(&self.pixel, None);
            for (pass, view) in [(&self.horizontal, input), (&self.vertical, &self.middle)] {
                context.OMSetRenderTargets(Some(&[Some(pass.target.clone())]), None);
                context.RSSetViewports(Some(&[pass.viewport]));
                context.PSSetConstantBuffers(0, Some(&[Some(pass.constants.clone())]));
                context.PSSetShaderResources(0, Some(&[Some(view.clone())]));
                context.Draw(3, 0);
                // A texture cannot be read by the next pass while it is still a target, or the
                // other way round on the next frame.
                context.PSSetShaderResources(0, Some(&[None]));
                context.OMSetRenderTargets(None, None);
            }
            Ok(&self.output)
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    /// A shader error would silently bring the blurry resize back.
    #[test]
    fn shaders_compile() {
        unsafe {
            assert!(!compile(s!("corner"), s!("vs_5_0")).unwrap().is_empty());
            assert!(!compile(s!("resize"), s!("ps_5_0")).unwrap().is_empty());
        }
    }
}
