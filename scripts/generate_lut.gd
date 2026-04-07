@tool
extends CanvasItem

@export_group("LUT Generation")
@export var palette: Texture2D
@export_enum(
    "2 bit (4x4x4)",
    "3 bit (8x8x8)",
    "4 bit (16x16x16)",
    "5 bit (32x32x32)",
    "6 bit (64x64x64)",
    "7 bit (128x128x128)",
) var bit_depth: int = 3

@export_enum(
    "sRGB", 
    "Linear RGB", 
    "Oklab"
) var color_space: int = 2

@export_tool_button("Generate") 
var generate_button = func():
    if _ensure_rd_context():
        _generate_texture_3d()

var _rd: RenderingDevice = null
var _shader_rid: RID
var _pipeline_rid: RID

func _ensure_rd_context() -> bool:
    if _rd != null:
        return true

    _rd = RenderingServer.create_local_rendering_device()

    var spirv: RDShaderSPIRV = load("res://shaders/compute_lut.glsl").get_spirv()

    var error := spirv.get_stage_compile_error(RenderingDevice.SHADER_STAGE_COMPUTE)
    if error != "":
        push_error("Shader compile error:\n" + error)
        return false

    _shader_rid = _rd.shader_create_from_spirv(spirv)
    if not _shader_rid.is_valid():
        push_error("Failed to create shader RID")
        return false

    _pipeline_rid = _rd.compute_pipeline_create(_shader_rid)
    if not _pipeline_rid.is_valid():
        push_error("Failed to create compute pipeline")
        return false

    return true

func _exit_tree():
    if _rd == null:
        return

    if _pipeline_rid.is_valid():
        _rd.free_rid(_pipeline_rid)

    if _shader_rid.is_valid():
        _rd.free_rid(_shader_rid)

    _rd.free()
    _rd = null
    _shader_rid = RID()
    _pipeline_rid = RID()

func _generate_texture_3d():
    var start = Time.get_ticks_usec() 
    var size := 4 << bit_depth
    var texture_format := RDTextureFormat.new()
    texture_format.texture_type = RenderingDevice.TEXTURE_TYPE_3D
    texture_format.width = size
    texture_format.height = size
    texture_format.depth = size
    texture_format.format = RenderingDevice.DATA_FORMAT_R8G8B8A8_UNORM
    texture_format.usage_bits = (
        RenderingDevice.TEXTURE_USAGE_STORAGE_BIT |
        RenderingDevice.TEXTURE_USAGE_CAN_COPY_FROM_BIT
    )
    

    if palette == null:
        push_error("Palette texture is null")
        return

    var palette_image: Image = palette.get_image()
    palette_image.convert(Image.FORMAT_RGBA8)

    var palette_format := RDTextureFormat.new()
    palette_format.texture_type = RenderingDevice.TEXTURE_TYPE_2D
    palette_format.width = palette_image.get_width()
    palette_format.height = palette_image.get_height()
    palette_format.format = RenderingDevice.DATA_FORMAT_R8G8B8A8_UNORM
    palette_format.usage_bits = RenderingDevice.TEXTURE_USAGE_SAMPLING_BIT

    var palette_view := RDTextureView.new()

    var palette_rid := _rd.texture_create(
        palette_format,
        palette_view,
        [palette_image.get_data()]
    )
    
    var sampler_state := RDSamplerState.new()
    sampler_state.min_filter = RenderingDevice.SAMPLER_FILTER_NEAREST
    sampler_state.mag_filter = RenderingDevice.SAMPLER_FILTER_NEAREST
    sampler_state.repeat_u = RenderingDevice.SAMPLER_REPEAT_MODE_CLAMP_TO_EDGE
    sampler_state.repeat_v = RenderingDevice.SAMPLER_REPEAT_MODE_CLAMP_TO_EDGE
    var sampler_rid := _rd.sampler_create(sampler_state)
    var texture_rid := _rd.texture_create(texture_format, RDTextureView.new())

    var output_uniform := RDUniform.new()
    output_uniform.uniform_type = RenderingDevice.UNIFORM_TYPE_IMAGE
    output_uniform.binding = 0
    output_uniform.add_id(texture_rid)
    
    var palette_uniform := RDUniform.new()
    palette_uniform.uniform_type = RenderingDevice.UNIFORM_TYPE_SAMPLER_WITH_TEXTURE
    palette_uniform.binding = 1
    palette_uniform.add_id(sampler_rid)
    palette_uniform.add_id(palette_rid)

    var uniform_set_rid := _rd.uniform_set_create(
        [output_uniform, palette_uniform], _shader_rid, 0
    )

    var compute_list := _rd.compute_list_begin()
    _rd.compute_list_bind_compute_pipeline(compute_list, _pipeline_rid)
    
    var push_data := PackedInt32Array([
        size, color_space, 0, 0
    ]).to_byte_array()
    _rd.compute_list_set_push_constant(
        compute_list,
        push_data,
        push_data.size()
    )
    
    _rd.compute_list_bind_uniform_set(compute_list, uniform_set_rid, 0)
    
    var groups = int(ceil(size / 8.0))
    _rd.compute_list_dispatch(compute_list, groups, groups, groups)

    _rd.compute_list_end()
    _rd.submit()
    _rd.sync()

    var bytes := _rd.texture_get_data(texture_rid, 0)

    var images: Array[Image] = []
    var slice_size := size * size * 4

    for z in range(size):
        var offset := z * slice_size
        var slice := bytes.slice(offset, offset + slice_size)

        images.append(Image.create_from_data(
            size, size, false, Image.FORMAT_RGBA8, slice
        ))

    var tex3d := ImageTexture3D.new()
    var err := tex3d.create(Image.FORMAT_RGBA8, size, size, size, false, images)

    if err == OK:
        material.set_shader_parameter("LookUpTable", tex3d)
        print("Generated LUT in %f ms " % [(Time.get_ticks_usec() - start) / 1000.0])
    else:
        push_error("Failed to create ImageTexture3D")

    if uniform_set_rid.is_valid():
        _rd.free_rid(uniform_set_rid)

    if texture_rid.is_valid():
        _rd.free_rid(texture_rid)
        
    if palette_rid.is_valid():
        _rd.free_rid(palette_rid)
