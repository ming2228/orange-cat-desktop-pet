#define CGLTF_IMPLEMENTATION
#include "external.hpp"
#include <functional>
#include <memory>
namespace cat {
static void require(bool value, const char *message) {
    if (!value)
        throw std::runtime_error(message);
}
static std::vector<float> floats(const cgltf_accessor *a) {
    if (!a)
        return {};
    require(a->count <= 1000000, "GLB accessor exceeds limit");
    size_t n = cgltf_accessor_unpack_floats(a, nullptr, 0);
    require(n <= 16000000, "GLB attribute exceeds limit");
    std::vector<float> v(n);
    require(cgltf_accessor_unpack_floats(a, v.data(), n) == n, "Cannot read GLB attribute");
    for (float f : v)
        require(std::isfinite(f), "Non-finite model data");
    return v;
}
static cgltf_accessor *attribute(const cgltf_attribute *a, size_t n, cgltf_attribute_type type,
                                 int index = 0) {
    for (size_t i = 0; i < n; i++)
        if (a[i].type == type && a[i].index == index)
            return a[i].data;
    return nullptr;
}
static json extras(const cgltf_extras &source) {
    return source.data ? json::parse(source.data) : json::object();
}
ExternalPet::ExternalPet(const fs::path &folder) {
    manifest = readJson(folder / "model.json", 64 * 1024);
    require(manifest.at("schemaVersion") == 1, "Unsupported model schema");
    name = manifest.at("name");
    require(!name.empty() && wide(name).size() <= 60, "Invalid model name");
    float scale = manifest.at("scale");
    require(std::isfinite(scale) && scale >= .05f && scale <= 20, "Invalid model scale");
    workstationScale = manifest.value("workstationScale", 1.f);
    require(std::isfinite(workstationScale) && workstationScale >= .75f && workstationScale <= 1,
            "Invalid workstation scale");
    std::string forward = manifest.at("forward");
    std::map<std::string, float> orientations{{"+Z", 0}, {"-Z", pi}, {"+X", -pi / 2}, {"-X", pi / 2}};
    require(orientations.count(forward), "Invalid model orientation");
    auto glb = bytes(folder / "pet.glb", 25 * 1024 * 1024);
    cgltf_options options{};
    cgltf_data *parsed = nullptr;
    require(cgltf_parse(&options, glb.data(), glb.size(), &parsed) == cgltf_result_success,
            "Cannot parse pet.glb");
    std::unique_ptr<cgltf_data, decltype(&cgltf_free)> data(parsed, cgltf_free);
    require(data->file_type == cgltf_file_type_glb && data->scene, "Model must contain a default GLB scene");
    require(data->nodes_count > 0 && data->nodes_count <= 8192 && data->meshes_count <= 512,
            "Model exceeds node or mesh limits");
    const std::set<std::string> supportedExtensions{"KHR_materials_unlit", "KHR_texture_transform",
                                                    "KHR_mesh_quantization",
                                                    "KHR_materials_emissive_strength"};
    for (size_t i = 0; i < data->extensions_required_count; i++)
        require(supportedExtensions.count(data->extensions_required[i]),
                "Required GLB extension is not supported");
    for (size_t i = 0; i < data->buffers_count; i++)
        require(!data->buffers[i].uri, "External GLB buffers are not allowed");
    require(cgltf_load_buffers(&options, data.get(), nullptr) == cgltf_result_success,
            "Cannot load GLB buffers");
    require(cgltf_validate(data.get()) == cgltf_result_success, "Invalid GLB data");
    base.resize(data->nodes_count);
    std::set<int> active;
    std::function<void(cgltf_node *)> visit = [&](cgltf_node *n) {
        int i = int(n - data->nodes);
        require(!active.count(i), "GLB scene contains duplicate nodes");
        active.insert(i);
        order.push_back(i);
        for (size_t c = 0; c < n->children_count; c++)
            visit(n->children[c]);
    };
    for (size_t i = 0; i < data->scene->nodes_count; i++)
        visit(data->scene->nodes[i]);
    for (int i : order) {
        auto &n = data->nodes[i];
        Node node;
        node.parent = n.parent ? int(n.parent - data->nodes) : -1;
        if (node.parent >= 0)
            require(active.count(node.parent), "GLB scene has an external parent");
        node.position = {n.translation[0], n.translation[1], n.translation[2]};
        node.rotation = Q{n.rotation[0], n.rotation[1], n.rotation[2], n.rotation[3]}.normalized();
        node.scale = {n.scale[0], n.scale[1], n.scale[2]};
        node.matrix = n.has_matrix;
        if (node.matrix)
            std::copy(n.matrix, n.matrix + 16, node.local.v.begin());
        if (n.weights_count)
            node.weights.assign(n.weights, n.weights + n.weights_count);
        else if (n.mesh && n.mesh->weights_count)
            node.weights.assign(n.mesh->weights, n.mesh->weights + n.mesh->weights_count);
        base[i] = node;
        if (n.name) {
            require(!names.count(n.name), "Duplicate node names in default scene");
            names[n.name] = i;
        }
    }
    auto nodeIndex = [&](const json &j) {
        std::string id = j.get<std::string>();
        require(id.size() > 0 && id.size() <= 64 &&
                    std::all_of(id.begin(), id.end(),
                                [](unsigned char c) { return std::isalnum(c) || c == '_'; }),
                "Invalid control node identifier");
        require(names.count(id), "Control node not found");
        return names.at(id);
    };
    nodes = base;
    world.resize(base.size());
    rebuild();
    int seat = nodeIndex(manifest.at("seat"));
    root = transform({.045f, 0, -.13f}, {0, orientations[forward], 0}, {scale, scale, scale}) *
           transform(world[seat].position() * -1);
    std::set<int> controls{seat};
    for (int a = 0; a < 2; a++) {
        auto config = manifest.at("arms").at(a == 0 ? "right" : "left");
        const char *roles[] = {"shoulder", "elbow", "wrist", "contact"};
        for (int k = 0; k < 4; k++) {
            int n = nodeIndex(config.at(roles[k]));
            require(controls.insert(n).second, "Control nodes must be distinct");
            arms[a].nodes[k] = n;
            if (k)
                require(base[n].parent == arms[a].nodes[k - 1], "Arm nodes must be a direct chain");
        }
        arms[a].follow = config.value("followForearm", false);
        auto &arm = arms[a];
        arm.upper = length(world[arm.nodes[1]].position() - world[arm.nodes[0]].position());
        arm.lower = length(world[arm.nodes[2]].position() - world[arm.nodes[1]].position());
        require(std::min(arm.upper, arm.lower) >= .001f, "Arm segments must have nonzero length");
        for (int k = 0; k < 3; k++) {
            auto &m = world[arm.nodes[k]];
            float x = length({m.v[0], m.v[1], m.v[2]}), y = length({m.v[4], m.v[5], m.v[6]}),
                  z = length({m.v[8], m.v[9], m.v[10]});
            require(x > 0 && std::abs(x - y) < x * .001f && std::abs(x - z) < x * .001f &&
                        dot(cross({m.v[0], m.v[1], m.v[2]}, {m.v[4], m.v[5], m.v[6]}),
                            {m.v[8], m.v[9], m.v[10]}) > 0,
                    "Arm bones require positive uniform scale");
        }
        arm.aimed = world[arm.nodes[3]].position();
    }
    require(data->images_count <= 512 && data->textures_count <= 2048, "Too many model images or textures");
    images.resize(data->images_count);
    for (size_t i = 0; i < data->images_count; i++) {
        auto &image = data->images[i];
        require(image.buffer_view && !image.uri && image.mime_type &&
                    (strcmp(image.mime_type, "image/png") == 0 || strcmp(image.mime_type, "image/jpeg") == 0),
                "Model images must be embedded PNG or JPEG");
        auto view = image.buffer_view;
        auto raw = static_cast<const uint8_t *>(cgltf_buffer_view_data(view));
        require(raw && view->size <= 25 * 1024 * 1024, "Invalid embedded image");
        images[i].assign(raw, raw + view->size);
    }
    for (size_t i = 0; i < data->textures_count; i++) {
        auto &t = data->textures[i];
        require(t.image && !t.has_basisu && !t.has_webp, "Unsupported model texture");
        TextureMap map;
        map.image = int(t.image - data->images);
        if (t.sampler) {
            map.wrapS = t.sampler->wrap_s;
            map.wrapT = t.sampler->wrap_t;
            if (t.sampler->min_filter)
                map.minFilter = t.sampler->min_filter;
            if (t.sampler->mag_filter)
                map.magFilter = t.sampler->mag_filter;
        }
        textures.push_back(map);
    }
    size_t vertexTotal = 0, indexTotal = 0, morphBytes = 0;
    std::set<CurveArm> curveArms;
    for (int ni : order) {
        auto &n = data->nodes[ni];
        if (!n.mesh)
            continue;
        auto nodeExtras = extras(n.extras);
        auto curveArm = CurveArm::none;
        if (nodeExtras.contains("catKeyboardCurveArm")) {
            const auto &side = nodeExtras.at("catKeyboardCurveArm");
            require(side == "right" || side == "left", "Invalid curve-driven forelimb side");
            curveArm = side == "right" ? CurveArm::right : CurveArm::left;
            require(n.skin && n.mesh->primitives_count == 1 && curveArms.insert(curveArm).second,
                    "Each curve-driven forelimb needs one skinned primitive");
        }
        for (size_t p = 0; p < n.mesh->primitives_count; p++) {
            auto &primitive = n.mesh->primitives[p];
            require(primitive.type == cgltf_primitive_type_triangles && !primitive.has_draco_mesh_compression,
                    "Only uncompressed triangle meshes are supported");
            ExternalPrimitive mesh;
            mesh.node = ni;
            mesh.curveArm = curveArm;
            auto positions =
                attribute(primitive.attributes, primitive.attributes_count, cgltf_attribute_type_position);
            require(positions && positions->count > 0 && positions->count <= 1000000,
                    "Invalid model vertices");
            size_t count = positions->count;
            vertexTotal += count;
            require(vertexTotal <= 1000000, "Model has too many vertices");
            auto pos = floats(positions),
                 normal = floats(attribute(primitive.attributes, primitive.attributes_count,
                                           cgltf_attribute_type_normal)),
                 color = floats(
                     attribute(primitive.attributes, primitive.attributes_count, cgltf_attribute_type_color));
            auto joints = floats(attribute(primitive.attributes, primitive.attributes_count,
                                           cgltf_attribute_type_joints)),
                 weights = floats(attribute(primitive.attributes, primitive.attributes_count,
                                            cgltf_attribute_type_weights));
            require(pos.size() == count * 3, "Invalid positions");
            require(normal.empty() || normal.size() == count * 3, "Invalid normals");
            require(color.empty() || color.size() == count * 3 || color.size() == count * 4,
                    "Invalid vertex colors");
            if (n.skin)
                require(joints.size() == count * 4 && weights.size() == count * 4,
                        "Skinned model needs joint indices and weights");
            if (primitive.indices) {
                mesh.indices.resize(primitive.indices->count);
                for (size_t k = 0; k < mesh.indices.size(); k++) {
                    size_t index = cgltf_accessor_read_index(primitive.indices, k);
                    require(index < count, "Invalid model triangle index");
                    mesh.indices[k] = uint32_t(index);
                }
            } else {
                mesh.indices.resize(count);
                for (size_t k = 0; k < count; k++)
                    mesh.indices[k] = uint32_t(k);
            }
            require(mesh.indices.size() % 3 == 0, "Invalid model triangles");
            indexTotal += mesh.indices.size();
            require(indexTotal <= 3000000, "Model has too many indices");
            if (normal.empty()) {
                normal.resize(count * 3);
                for (size_t k = 0; k < mesh.indices.size(); k += 3) {
                    int a = mesh.indices[k], b = mesh.indices[k + 1], c = mesh.indices[k + 2];
                    V3 x{pos[a * 3], pos[a * 3 + 1], pos[a * 3 + 2]},
                        y{pos[b * 3], pos[b * 3 + 1], pos[b * 3 + 2]},
                        z{pos[c * 3], pos[c * 3 + 1], pos[c * 3 + 2]}, nn = cross(y - x, z - x);
                    for (int i : {a, b, c}) {
                        normal[i * 3] += nn.x;
                        normal[i * 3 + 1] += nn.y;
                        normal[i * 3 + 2] += nn.z;
                    }
                }
                for (size_t k = 0; k < count; k++) {
                    auto nn = normalized({normal[k * 3], normal[k * 3 + 1], normal[k * 3 + 2]});
                    normal[k * 3] = nn.x;
                    normal[k * 3 + 1] = nn.y;
                    normal[k * 3 + 2] = nn.z;
                }
            }
            float factor[4] = {1, 1, 1, 1};
            cgltf_texture_view *views[5] = {};
            if (auto m = primitive.material) {
                mesh.material = m->name ? m->name : "";
                mesh.doubleSided = m->double_sided;
                mesh.surface.flags = (m->unlit ? 1 : 0) | (m->alpha_mode == cgltf_alpha_mode_blend ? 2 : 0) |
                                     4 | (m->double_sided ? 8 : 0);
                auto materialExtras = extras(m->extras);
                if (materialExtras.contains("catKeyboardPreserveColor") &&
                    materialExtras.at("catKeyboardPreserveColor") == true)
                    mesh.surface.flags |= Surface::preservesColor;
                mesh.surface.alphaTest = m->alpha_mode == cgltf_alpha_mode_mask ? m->alpha_cutoff : 0;
                mesh.surface.emissive = {m->emissive_factor[0], m->emissive_factor[1], m->emissive_factor[2]};
                if (m->has_emissive_strength)
                    mesh.surface.emissive = mesh.surface.emissive * m->emissive_strength.emissive_strength;
                auto &pbr = m->pbr_metallic_roughness;
                std::copy(pbr.base_color_factor, pbr.base_color_factor + 4, factor);
                mesh.surface.roughness = pbr.roughness_factor;
                mesh.surface.metalness = pbr.metallic_factor;
                mesh.surface.normalScale = {m->normal_texture.scale, m->normal_texture.scale};
                mesh.surface.occlusion = m->occlusion_texture.scale;
                views[0] = &pbr.base_color_texture;
                views[1] = &m->normal_texture;
                views[2] = &pbr.metallic_roughness_texture;
                views[3] = &m->emissive_texture;
                views[4] = &m->occlusion_texture;
            }
            std::vector<float> uv[5];
            for (int k = 0; k < 5; k++)
                if (views[k] && views[k]->texture) {
                    auto view = views[k];
                    mesh.maps[k] = textures.at(view->texture - data->textures);
                    mesh.surface.textures |= 1 << k;
                    int coord = view->has_transform && view->transform.has_texcoord ? view->transform.texcoord
                                                                                    : view->texcoord;
                    uv[k] = floats(attribute(primitive.attributes, primitive.attributes_count,
                                             cgltf_attribute_type_texcoord, coord));
                    require(uv[k].size() == count * 2, "Texture UV channel is missing");
                    if (view->has_transform)
                        for (size_t v = 0; v < count; v++) {
                            float x = uv[k][v * 2] * view->transform.scale[0],
                                  y = uv[k][v * 2 + 1] * view->transform.scale[1],
                                  r = view->transform.rotation;
                            uv[k][v * 2] = std::cos(r) * x - std::sin(r) * y + view->transform.offset[0];
                            uv[k][v * 2 + 1] = std::sin(r) * x + std::cos(r) * y + view->transform.offset[1];
                        }
                }
            if (curveArm != CurveArm::none) {
                require(!mesh.surface.textures && !(mesh.surface.flags & 2) && !primitive.targets_count,
                        "Curve-driven forelimbs cannot use textures, blending or morph targets");
                uv[0] = floats(attribute(primitive.attributes, primitive.attributes_count,
                                         cgltf_attribute_type_texcoord));
                require(uv[0].size() == count * 2 && std::all_of(uv[0].begin(), uv[0].end(),
                            [](float value) { return value >= 0 && value <= 1; }),
                        "Curve-driven forelimbs need UV coordinates between zero and one");
            }
            mesh.matrixOffset = int(palette.size());
            if (n.skin) {
                require(n.skin->joints_count > 0 && n.skin->joints_count <= 8192, "Too many skeleton joints");
                auto inverseBinds = floats(n.skin->inverse_bind_matrices);
                require(inverseBinds.empty() || inverseBinds.size() == n.skin->joints_count * 16,
                        "Invalid inverse bind matrices");
                for (size_t j = 0; j < n.skin->joints_count; j++) {
                    int index = int(n.skin->joints[j] - data->nodes);
                    require(active.count(index), "Skeleton joint is outside default scene");
                    mesh.joints.push_back(index);
                    M4 inv;
                    if (!inverseBinds.empty())
                        std::copy(inverseBinds.begin() + j * 16, inverseBinds.begin() + (j + 1) * 16,
                                  inv.v.begin());
                    mesh.inverseBinds.push_back(inv);
                }
            } else {
                mesh.joints.push_back(ni);
                mesh.inverseBinds.emplace_back();
            }
            palette.resize(palette.size() + mesh.joints.size());
            require(palette.size() <= 8192, "Too many joint transforms");
            mesh.vertices.resize(count);
            for (size_t k = 0; k < count; k++) {
                auto &v = mesh.vertices[k];
                v.position = {pos[k * 3], pos[k * 3 + 1], pos[k * 3 + 2]};
                mesh.center += v.position * (1.f / count);
                v.normal = {normal[k * 3], normal[k * 3 + 1], normal[k * 3 + 2]};
                float c[4] = {1, 1, 1, 1};
                if (!color.empty()) {
                    size_t stride = color.size() / count;
                    for (size_t j = 0; j < stride; j++)
                        c[j] = color[k * stride + j];
                }
                v.color = {c[0] * factor[0], c[1] * factor[1], c[2] * factor[2], c[3] * factor[3]};
                if (n.skin) {
                    float *ji = &v.joints.x;
                    float *we = &v.weights.x;
                    float sum = 0;
                    for (int j = 0; j < 4; j++) {
                        float index = joints[k * 4 + j];
                        require(index >= 0 && index < mesh.joints.size() && std::floor(index) == index &&
                                    weights[k * 4 + j] >= 0,
                                "Invalid skin weights or joints");
                        ji[j] = index;
                        we[j] = weights[k * 4 + j];
                        sum += we[j];
                    }
                    require(sum > 0, "Skin weights sum to zero");
                    for (int j = 0; j < 4; j++)
                        we[j] /= sum;
                } else {
                    v.joints = {};
                    v.weights = {1, 0, 0, 0};
                }
                for (int j = 0; j < 5; j++)
                    if (!uv[j].empty())
                        v.uv[j] = {uv[j][k * 2], uv[j][k * 2 + 1]};
            }
            mesh.morphCount = int(primitive.targets_count);
            require(mesh.morphCount <= 64, "Too many morph targets");
            mesh.morphOffset = int(morphWeights.size());
            morphWeights.resize(morphWeights.size() + mesh.morphCount);
            if (nodes[ni].weights.empty())
                nodes[ni].weights.resize(mesh.morphCount);
            base[ni].weights = nodes[ni].weights;
            require(nodes[ni].weights.size() == size_t(mesh.morphCount), "Morph weight count mismatch");
            morphBytes += size_t(mesh.morphCount) * count * 24;
            require(morphBytes <= 32000000, "Morph target data exceeds limit");
            for (size_t target = 0; target < primitive.targets_count; target++) {
                auto &t = primitive.targets[target];
                auto positions =
                         floats(attribute(t.attributes, t.attributes_count, cgltf_attribute_type_position)),
                     normals =
                         floats(attribute(t.attributes, t.attributes_count, cgltf_attribute_type_normal));
                require((positions.empty() || positions.size() == count * 3) &&
                            (normals.empty() || normals.size() == count * 3),
                        "Invalid morph target");
                for (size_t v = 0; v < count; v++) {
                    mesh.deltas.push_back(
                        positions.empty() ? V3{}
                                          : V3{positions[v * 3], positions[v * 3 + 1], positions[v * 3 + 2]});
                    mesh.deltas.push_back(
                        normals.empty() ? V3{} : V3{normals[v * 3], normals[v * 3 + 1], normals[v * 3 + 2]});
                }
            }
            primitives.push_back(std::move(mesh));
            require(primitives.size() <= 512, "Too many mesh primitives");
        }
    }
    require(!primitives.empty(), "Model contains no triangles");
    for (size_t i = 0; i < data->animations_count; i++) {
        auto &a = data->animations[i];
        Clip clip;
        for (size_t k = 0; k < a.channels_count; k++) {
            auto &channel = a.channels[k];
            int index = int(channel.target_node - data->nodes);
            if (!active.count(index))
                continue;
            require(!base[index].matrix, "Animated nodes must use TRS transforms");
            auto &sampler = *channel.sampler;
            Track track{index,
                        channel.target_path,
                        sampler.interpolation,
                        floats(sampler.input),
                        floats(sampler.output),
                        channel.target_path == cgltf_animation_path_type_rotation ? 4
                        : channel.target_path == cgltf_animation_path_type_weights
                            ? int(base[index].weights.size())
                            : 3};
            require(!track.times.empty() && track.width > 0, "Invalid animation track");
            for (size_t f = 1; f < track.times.size(); f++)
                require(track.times[f] > track.times[f - 1], "Animation times must increase");
            require(track.values.size() ==
                        track.times.size() * track.width *
                            (sampler.interpolation == cgltf_interpolation_type_cubic_spline ? 3 : 1),
                    "Animation output size mismatch");
            clip.duration = std::max(clip.duration, track.times.back());
            clip.tracks.push_back(std::move(track));
        }
        if (a.name) {
            require(!clipNames.count(a.name), "Duplicate animation names");
            clipNames[a.name] = int(clips.size());
        }
        clips.push_back(std::move(clip));
    }
    auto animation = manifest.value("animations", json::object());
    auto clipIndex = [&](const json &v) {
        std::string id = v;
        require(clipNames.count(id), "Animation clip not found");
        int i = clipNames.at(id);
        require(clips[i].duration > 0, "Animation has no duration");
        return i;
    };
    if (animation.contains("idle"))
        idle = clipIndex(animation["idle"]);
    if (animation.contains("sleep"))
        sleepClip = clipIndex(animation["sleep"]);
    std::set<int> fixedSeat, fixedControls;
    for (int n = seat; n >= 0; n = base[n].parent)
        fixedSeat.insert(n);
    fixedControls = fixedSeat;
    for (auto &arm : arms)
        for (int n : arm.nodes)
            for (int a = n; a >= 0; a = base[a].parent)
                fixedControls.insert(a);
    auto validateClip = [&](int clip, const std::set<int> &fixed) {
        if (clip >= 0)
            for (auto &track : clips[clip].tracks)
                require(!fixed.count(track.node), "Animation moves protected seat or arm control nodes");
    };
    validateClip(idle, fixedControls);
    validateClip(sleepClip, fixedSeat);
    require(curveArms.empty() || curveArms.size() == std::size(arms),
            "Curve-driven forelimbs must include both sides");
    if (!curveArms.empty())
        curveMatrices.emplace();
    auto appearance = manifest.value("appearance", json::object());
    require(appearance.value("skins", json::array()).size() <= 64 &&
                appearance.value("components", json::array()).size() <= 64,
            "Too many appearance options");
    std::set<std::string> componentIDs;
    size_t noteBindings = 0;
    if (appearance.contains("components"))
        for (auto &component : appearance["components"]) {
            std::string id = component.at("id");
            require(!id.empty() && componentIDs.insert(id).second, "Invalid component identifier");
            require(id.size() <= 64 && component.at("name").is_string() &&
                        !component.at("name").get<std::string>().empty(),
                    "Invalid component name");
            ComponentBinding binding;
            binding.id = id;
            for (auto &node : component.at("nodes")) {
                require(names.count(node.get<std::string>()), "Component node not found");
                binding.roots.push_back(names.at(node.get<std::string>()));
            }
            if (component.contains("musicNoteAnchors")) {
                const auto &anchors = component.at("musicNoteAnchors");
                require(++noteBindings <= 32 && anchors.is_array() && anchors.size() == 2,
                        "Music note anchors need two nodes");
                std::array<int, 2> indices{nodeIndex(anchors[0]), nodeIndex(anchors[1])};
                require(indices[0] != indices[1], "Music note anchors must be distinct");
                for (int index : indices) {
                    bool inside = false;
                    for (int node = index; node >= 0 && !inside; node = base[node].parent)
                        inside = std::find(binding.roots.begin(), binding.roots.end(), node) != binding.roots.end();
                    require(inside, "Music note anchors must belong to their component");
                }
                binding.noteAnchors = indices;
            }
            componentBindings.push_back(std::move(binding));
            if (component.value("defaultVisible", false))
                components.insert(id);
        }
    selectedSkin = appearance.value("defaultSkin", std::string("original"));
    std::set<std::string> skinIDs{"original"};
    if (appearance.contains("skins"))
        for (auto &skin : appearance["skins"]) {
            require(skinIDs.insert(skin.at("id").get<std::string>()).second, "Duplicate skin identifier");
            require(skin.at("id").get<std::string>().size() <= 64 && skin.at("name").is_string() &&
                        !skin.at("name").get<std::string>().empty(),
                    "Invalid skin name");
            for (auto &map : skin.at("textures")) {
                int texture = map.at("texture");
                require(texture >= 0 && size_t(texture) < textures.size(), "Skin texture does not exist");
                std::string material = map.at("material");
                require(std::none_of(primitives.begin(), primitives.end(), [&](const auto &primitive) {
                            return primitive.curveArm != CurveArm::none && primitive.material == material;
                        }), "Curve-driven forelimbs cannot use alternate textures");
                int found = 0;
                for (size_t i = 0; i < data->materials_count; i++)
                    if (data->materials[i].name && material == data->materials[i].name)
                        found++;
                require(found == 1, "Skin material must be unique");
                skinBindings[skin.at("id").get<std::string>()][material] = texture;
            }
        }
    require(skinIDs.count(selectedSkin), "Default skin does not exist");
    std::set<std::pair<std::string, std::string>> bindings;
    if (animation.contains("triggers"))
        for (auto &binding : animation["triggers"]) {
            Trigger t;
            t.component = binding.at("component");
            t.kind = binding.at("trigger");
            require(componentIDs.count(t.component) && bindings.insert({t.component, t.kind}).second,
                    "Invalid animation trigger component");
            require((t.kind == "componentShown" && binding.at("playback") == "once") ||
                        (t.kind == "musicPlaying" && binding.at("playback") == "loop"),
                    "Invalid animation trigger mode");
            t.clip = clipIndex(binding.at("clip"));
            validateClip(t.clip, fixedControls);
            triggers.push_back(t);
        }
    update({}, {}, 0, 0, false);
}
void ExternalPet::rebuild() {
    for (int i : order) {
        auto &n = nodes[i];
        M4 local = n.matrix ? n.local : n.rotation.matrix(n.position, n.scale);
        world[i] = n.parent < 0 ? local : world[n.parent] * local;
    }
}
void ExternalPet::apply(int index, float time) {
    if (index < 0)
        return;
    auto &clip = clips[index];
    for (auto &t : clip.tracks) {
        size_t high = std::upper_bound(t.times.begin(), t.times.end(), time) - t.times.begin();
        size_t lo = high ? high - 1 : 0, hi = std::min(high, t.times.size() - 1);
        float span = t.times[hi] - t.times[lo],
              amount = span > 0 ? std::clamp((time - t.times[lo]) / span, 0.f, 1.f) : 0;
        bool cubic = t.interpolation == cgltf_interpolation_type_cubic_spline;
        int stride = t.width * (cubic ? 3 : 1), offset = cubic ? t.width : 0;
        std::vector<float> value(t.width);
        for (int k = 0; k < t.width; k++) {
            float a = t.values[lo * stride + offset + k], b = t.values[hi * stride + offset + k];
            if (t.interpolation == cgltf_interpolation_type_step || lo == hi)
                value[k] = a;
            else if (cubic) {
                float f = amount, ff = f * f, fff = ff * f;
                value[k] = (2 * fff - 3 * ff + 1) * a +
                           (fff - 2 * ff + f) * span * t.values[lo * stride + 2 * t.width + k] +
                           (-2 * fff + 3 * ff) * b + (fff - ff) * span * t.values[hi * stride + k];
            } else
                value[k] = lerp(a, b, amount);
        }
        auto &n = nodes[t.node];
        if (t.path == cgltf_animation_path_type_rotation) {
            if (!cubic && t.interpolation != cgltf_interpolation_type_step) {
                auto start = t.values.data() + lo * stride;
                auto end = t.values.data() + hi * stride;
                n.rotation = Q::slerp({start[0], start[1], start[2], start[3]},
                                      {end[0], end[1], end[2], end[3]}, amount);
            } else
                n.rotation = Q{value[0], value[1], value[2], value[3]}.normalized();
        } else if (t.path == cgltf_animation_path_type_translation)
            n.position = {value[0], value[1], value[2]};
        else if (t.path == cgltf_animation_path_type_scale)
            n.scale = {value[0], value[1], value[2]};
        else if (t.path == cgltf_animation_path_type_weights)
            n.weights = value;
    }
}
void ExternalPet::pointBone(int bone, int next, V3 target) {
    V3 pivot = world[bone].position();
    Q delta = Q::turn(world[next].position() - pivot, target - pivot);
    int parent = nodes[bone].parent;
    Q pq = parent < 0 ? Q{} : Q::fromMatrix(world[parent]);
    nodes[bone].rotation = (pq.conjugate() * delta * Q::fromMatrix(world[bone])).normalized();
    rebuild();
}
void ExternalPet::solveArm(int index, std::optional<V3> target, float dt) {
    auto &arm = arms[index];
    int shoulder = arm.nodes[0], elbow = arm.nodes[1], wrist = arm.nodes[2], contact = arm.nodes[3];
    V3 start = world[shoulder].position(), joint = world[elbow].position(), end = world[wrist].position(),
       rest = world[contact].position();
    V3 aimed = target ? inverse(root).point(*target) : rest;
    arm.aimed += (aimed - arm.aimed) * (1 - std::exp(-27 * dt));
    if (length(arm.aimed - rest) < 1e-5)
        return;
    Q orientation = Q::fromMatrix(world[wrist]);
    V3 offset = rest - end;
    if (arm.follow) {
        V3 a = rest - joint, b = arm.aimed - joint;
        float angle = std::atan2(b.x, b.z) - std::atan2(a.x, a.z);
        Q turn = Q::axis({0, 1, 0}, clamp(std::atan2(std::sin(angle), std::cos(angle)), .70f));
        offset = turn.act(offset);
        orientation = turn * orientation;
    }
    V3 displacement = arm.aimed - offset - start;
    float distance = length(displacement),
          reach =
              std::clamp(distance, std::abs(arm.upper - arm.lower) + 1e-5f, arm.upper + arm.lower - 1e-5f);
    V3 direction = normalized(distance < 1e-6f ? end - start : displacement), bend = joint - start;
    float projection = (arm.upper * arm.upper - arm.lower * arm.lower + reach * reach) / (2 * reach),
          height = std::sqrt(std::max(0.f, arm.upper * arm.upper - projection * projection));
    bend = bend - direction * dot(bend, direction);
    if (dot(bend, bend) < 1e-8f) {
        V3 fallback{index == 0 ? -.65f : .65f, -1, 0};
        bend = fallback - direction * dot(fallback, direction);
    }
    if (dot(bend, bend) < 1e-8f)
        bend = cross(direction, {0, 0, 1});
    pointBone(shoulder, elbow, start + direction * projection + normalized(bend) * height);
    pointBone(elbow, wrist, start + direction * reach);
    nodes[wrist].rotation = Q::fromMatrix(world[elbow]).conjugate() * orientation;
    rebuild();
}
void ExternalPet::updateCurveArms(const std::array<M4, 2> *paws) {
    if (paws) {
        for (int side = 0; side < 2; side++) {
            auto &wrist = nodes[arms[side].nodes[2]];
            const auto parent = root * world[wrist.parent];
            const auto &paw = (*paws)[side];
            wrist.position = inverse(parent).point(paw.position());
            wrist.rotation = Q::fromMatrix(parent).conjugate() * Q::fromMatrix(paw);
        }
        rebuild();
    }
    for (int side = 0; side < 2; side++) {
        const auto &arm = arms[side];
        (*curveMatrices)[side] = armCurve(root.point(world[arm.nodes[0]].position()),
                                        root.point(world[arm.nodes[2]].position()), side == 0 ? -1.f : 1.f);
    }
}
void ExternalPet::update(std::optional<V3> right, std::optional<V3> left, float dt, float sleep, bool music,
                         const std::array<M4, 2> *paws) {
    age += sleep == 1 ? 0 : dt;
    nodes = base;
    if (idle >= 0)
        apply(idle, std::fmod(age, clips[idle].duration));
    if (sleepClip >= 0 && sleep > 0)
        apply(sleepClip, sleep * clips[sleepClip].duration);
    for (auto &t : triggers)
        if (t.kind == "musicPlaying" && componentVisible(t.component) && sleep == 0 && music) {
            bool once = false;
            for (auto &other : triggers)
                if (other.component == t.component && other.kind == "componentShown" && other.time >= 0)
                    once = true;
            if (!once) {
                if (t.time < 0)
                    t.time = 0;
                t.time = std::fmod(t.time + dt, clips[t.clip].duration);
                apply(t.clip, t.time);
            }
        } else if (t.kind == "musicPlaying")
            t.time = -1;
    for (auto &t : triggers)
        if (t.kind == "componentShown" && t.time >= 0) {
            if (!componentVisible(t.component) || sleep > 0)
                t.time = -1;
            else {
                apply(t.clip, std::min(t.time, clips[t.clip].duration));
                t.time += dt;
                if (t.time > clips[t.clip].duration)
                    t.time = -1;
            }
        }
    rebuild();
    if (curveMatrices)
        updateCurveArms(paws);
    else if (sleep == 0) {
        solveArm(0, right, dt);
        solveArm(1, left, dt);
    }
    for (auto &p : primitives) {
        for (size_t k = 0; k < p.joints.size(); k++)
            palette[p.matrixOffset + k] = root * world[p.joints[k]] * p.inverseBinds[k];
        for (int k = 0; k < p.morphCount; k++)
            morphWeights[p.morphOffset + k] = nodes[p.node].weights[k];
    }
    lastMusic = music;
}
bool ExternalPet::visible(int node) const {
    for (auto &c : componentBindings)
        if (!components.count(c.id))
            for (int root : c.roots) {
                for (int n = node; n >= 0; n = base[n].parent)
                    if (n == root)
                        return false;
            }
    return true;
}
bool ExternalPet::componentVisible(const std::string &id) const {
    if (!components.count(id))
        return false;
    for (auto &component : componentBindings)
        if (component.id == id)
            for (auto &primitive : primitives)
                if (visible(primitive.node))
                    for (int root : component.roots)
                        for (int n = primitive.node; n >= 0; n = base[n].parent)
                            if (n == root)
                                return true;
    return false;
}
void ExternalPet::toggleComponent(const std::string &id) {
    std::map<std::string, bool> previous;
    for (auto &t : triggers)
        previous[t.component] = componentVisible(t.component);
    if (!components.erase(id))
        components.insert(id);
    for (auto &t : triggers) {
        bool visible = componentVisible(t.component);
        if (visible != previous[t.component])
            t.time = visible && t.kind == "componentShown" ? 0 : -1;
    }
}
bool ExternalPet::observesMusic() const {
    if (visibleNoteAnchors())
        return true;
    for (auto &t : triggers)
        if (t.kind == "musicPlaying" && componentVisible(t.component))
            return true;
    return false;
}
const std::array<int, 2> *ExternalPet::visibleNoteAnchors() const {
    for (const auto &component : componentBindings)
        if (component.noteAnchors && componentVisible(component.id) &&
            visible((*component.noteAnchors)[0]) && visible((*component.noteAnchors)[1]))
            return &*component.noteAnchors;
    return nullptr;
}
std::optional<std::array<V3, 2>> ExternalPet::musicNotePositions() const {
    if (auto anchors = visibleNoteAnchors())
        return std::array{root.point(world[(*anchors)[0]].position()),
                          root.point(world[(*anchors)[1]].position())};
    return std::nullopt;
}
bool ExternalPet::hasPendingComponentAnimation() const {
    for (auto &t : triggers)
        if (t.kind == "componentShown" && t.time >= 0)
            return true;
    return false;
}
int ExternalPet::skinTexture(const std::string &material) const {
    auto skin = skinBindings.find(selectedSkin);
    if (skin != skinBindings.end()) {
        auto map = skin->second.find(material);
        if (map != skin->second.end())
            return map->second;
    }
    return -1;
}
} // namespace cat
