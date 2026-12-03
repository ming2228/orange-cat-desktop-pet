#pragma once
#include "scene.hpp"
#include "../vendor/cgltf.h"
#include <optional>
namespace cat {
struct ExternalVertex {
    V3 position, normal;
    V4 color, joints, weights;
    V2 uv[5];
};
static_assert(sizeof(ExternalVertex) == 112);
struct alignas(16) Surface {
    static constexpr uint32_t preservesColor = 1 << 4;
    V3 emissive{};
    float roughness = 1;
    float metalness = 0, alphaTest = 0;
    uint32_t textures = 0, flags = 4;
    V2 normalScale{1, 1};
    float occlusion = 1, pad = 0;
};
enum class CurveArm : uint32_t { none, right, left };
struct TextureMap {
    int image = -1, wrapS = 10497, wrapT = 10497, minFilter = 9987, magFilter = 9729;
};
struct ExternalPrimitive {
    std::vector<ExternalVertex> vertices;
    std::vector<uint32_t> indices;
    std::vector<V3> deltas;
    std::vector<int> joints;
    std::vector<M4> inverseBinds;
    int node = -1, matrixOffset = 0, morphOffset = 0, morphCount = 0;
    Surface surface;
    TextureMap maps[5];
    std::string material;
    V3 center;
    bool doubleSided = false;
    CurveArm curveArm = CurveArm::none;
};
class ExternalPet {
    struct Node {
        int parent = -1;
        V3 position, scale{1, 1, 1};
        Q rotation;
        M4 local;
        bool matrix = false;
        std::vector<float> weights;
    };
    struct Track {
        int node;
        cgltf_animation_path_type path;
        cgltf_interpolation_type interpolation;
        std::vector<float> times, values;
        int width;
    };
    struct Clip {
        float duration = 0;
        std::vector<Track> tracks;
    };
    struct Arm {
        int nodes[4];
        bool follow = false;
        V3 aimed;
        float upper, lower;
    };
    struct Trigger {
        std::string component, kind;
        int clip;
        float time = -1;
    };
    std::vector<Node> base, nodes;
    std::vector<M4> world;
    std::vector<int> order;
    std::map<std::string, int> names;
    std::vector<Clip> clips;
    std::map<std::string, int> clipNames;
    std::vector<Trigger> triggers;
    struct ComponentBinding {
        std::string id;
        std::vector<int> roots;
        std::optional<std::array<int, 2>> noteAnchors;
    };
    std::vector<ComponentBinding> componentBindings;
    std::map<std::string, std::map<std::string, int>> skinBindings;
    bool componentVisible(const std::string &) const;
    const std::array<int, 2> *visibleNoteAnchors() const;
    Arm arms[2];
    std::optional<std::array<M4, 2>> curveMatrices;
    M4 root;
    int idle = -1, sleepClip = -1;
    float age = 0;
    bool lastMusic = false;
    void rebuild();
    void apply(int, float);
    void solveArm(int, std::optional<V3>, float);
    void pointBone(int, int, V3);
    void updateCurveArms(const std::array<M4, 2> *paws);

  public:
    std::string name, selectedSkin = "original";
    json manifest;
    std::vector<ExternalPrimitive> primitives;
    std::vector<std::vector<uint8_t>> images;
    std::vector<TextureMap> textures;
    std::vector<M4> palette;
    std::vector<float> morphWeights;
    std::set<std::string> components;
    float workstationScale = 1;
    explicit ExternalPet(const fs::path &folder);
    void update(std::optional<V3> right, std::optional<V3> left, float dt, float sleep, bool music,
                const std::array<M4, 2> *paws = nullptr);
    const auto &armCurves() const { return curveMatrices; }
    bool visible(int node) const;
    void toggleComponent(const std::string &);
    bool observesMusic() const;
    std::optional<std::array<V3, 2>> musicNotePositions() const;
    bool hasPendingComponentAnimation() const;
    int skinTexture(const std::string &material) const;
    V3 contactPosition(bool left) const { return root.point(world[arms[left ? 1 : 0].nodes[3]].position()); }
};
} // namespace cat
