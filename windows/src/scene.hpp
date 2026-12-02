#pragma once
#include "common.hpp"
#include <optional>
namespace cat {
struct Vertex {
    float position[3], normal[3], color[3], uv[2];
    uint32_t part, material;
};
static_assert(sizeof(Vertex) == 52);
struct Part {
    std::string name, bubble;
    int parent = -1;
    M4 local;
    uint32_t start = 0, count = 0;
};
struct Scene {
    json manifest;
    std::vector<Vertex> vertices;
    std::vector<uint32_t> indices;
    std::vector<Part> parts;
    std::map<std::string, int> slots;
    uint32_t opaque = 0, baseOpaque = 0;
    int slot(const std::string &name) const {
        auto it = slots.find(name);
        if (it == slots.end())
            throw std::runtime_error("Missing scene part: " + name);
        return it->second;
    }
    std::vector<M4> local() const {
        std::vector<M4> r;
        for (auto &p : parts)
            r.push_back(p.local);
        return r;
    }
    std::vector<M4> world(std::vector<M4> m) const {
        for (size_t i = 0; i < m.size(); i++)
            if (parts[i].parent >= 0)
                m[i] = m[parts[i].parent] * m[i];
        return m;
    }
    static Scene load(const fs::path &folder, const std::string &name) {
        Scene s;
        s.manifest = readJson(folder / (name + ".json"));
        auto &j = s.manifest;
        size_t v = j.at("vertexCount"), n = j.at("indexCount");
        if (j.at("version") != 2 || !v || v > 1000000 || !n || n > 3000000 || n % 3)
            throw std::runtime_error("Invalid mesh manifest");
        s.opaque = j.at("opaqueIndexCount");
        s.baseOpaque = j.value("baseOpaqueIndexCount", s.opaque);
        if (s.baseOpaque > s.opaque || s.opaque > n)
            throw std::runtime_error("Invalid mesh ranges");
        auto b = bytes(folder / (name + ".mesh"));
        if (b.size() != v * sizeof(Vertex) + n * 4)
            throw std::runtime_error("Invalid mesh length");
        s.vertices.resize(v);
        s.indices.resize(n);
        memcpy(s.vertices.data(), b.data(), v * sizeof(Vertex));
        memcpy(s.indices.data(), b.data() + v * sizeof(Vertex), n * 4);
        for (auto &p : j.at("parts")) {
            Part part;
            part.name = p.at("name");
            part.bubble = p.value("bubble", "");
            auto matrix = p.at("matrix").get<std::vector<float>>();
            if (matrix.size() != 16)
                throw std::runtime_error("Invalid transform");
            std::copy(matrix.begin(), matrix.end(), part.local.v.begin());
            if (p.contains("parent") && !p["parent"].is_null())
                part.parent = s.slot(p["parent"]);
            if (p.contains("componentRange")) {
                part.start = p["componentRange"]["start"];
                part.count = p["componentRange"]["count"];
                if (uint64_t(part.start) + part.count > s.opaque)
                    throw std::runtime_error("Invalid component");
            }
            if (s.slots.count(part.name))
                throw std::runtime_error("Duplicate part");
            s.slots[part.name] = int(s.parts.size());
            s.parts.push_back(part);
        }
        if (s.parts.empty() || s.parts.size() > 256)
            throw std::runtime_error("Invalid part count");
        for (auto i : s.indices)
            if (i >= v)
                throw std::runtime_error("Invalid mesh index");
        for (auto &p : s.vertices)
            if (p.part >= s.parts.size())
                throw std::runtime_error("Invalid vertex part");
        return s;
    }
};
inline V3 vector3(const json &j) {
    return {j.at(0).get<float>(), j.at(1).get<float>(), j.at(2).get<float>()};
}
struct Input {
    std::vector<std::string> keys, presses;
    float dx = 0, dy = 0;
    uint8_t buttons = 0, clicks = 0;
    bool protectedInput = false;
    bool active() const {
        return !protectedInput && (!keys.empty() || !presses.empty() || dx || dy || buttons || clicks);
    }
};
struct WakeInput {
    std::set<std::string> ignored;
    uint8_t buttons = 0;
    Input filter(Input in, bool awake) {
        if (in.protectedInput) {
            ignored.clear();
            buttons = 0;
            return in;
        }
        if (!awake) {
            ignored = {in.keys.begin(), in.keys.end()};
            buttons = in.buttons;
            return {};
        }
        for (auto i = ignored.begin(); i != ignored.end();)
            if (std::find(in.keys.begin(), in.keys.end(), *i) == in.keys.end() ||
                std::find(in.presses.begin(), in.presses.end(), *i) != in.presses.end())
                i = ignored.erase(i);
            else
                ++i;
        buttons &= in.buttons & ~in.clicks;
        in.keys.erase(
            std::remove_if(in.keys.begin(), in.keys.end(), [&](auto &k) { return ignored.count(k); }),
            in.keys.end());
        in.buttons &= ~buttons;
        return in;
    }
};
struct alignas(16) Frame {
    M4 camera, rightArm, leftArm;
    V4 tailBend;
    float mouth = 0, sleep = 0;
    uint32_t closedEyes = 0, skin = 0;
};
static_assert(sizeof(Frame) == 224);
struct Bubble {
    std::string label;
    V3 point;
};
struct Pose {
    Frame frame;
    std::vector<M4> body, keys;
    std::vector<Bubble> bubbles;
    std::optional<V3> rightTarget, leftTarget;
};
class Motion {
    V2 mouseTarget{}, mouseOffset{};
    bool mouseActive = false;
    float mouseIdle = 0;
    V3 paws[2] = {{-.58f, .70f, .16f}, {.56f, .70f, .16f}};
    std::map<std::string, float> keyDepth;
    std::map<int, float> buttonDepth;
    float lean = 0, leanSide = 0, headTurn = 0, headPitch = 0, headRoll = 0, tailPhase = 0, activity = 0,
          tailLean = 0, ears[2] = {}, age = 0, lastTail = -100, lastEar = -100;
    static float twitch(float a, float duration) {
        if (a < 0 || a >= duration)
            return 0;
        float n = std::sin(pi * a / duration);
        return n * n;
    }

  public:
    Pose update(const Scene &, const Scene &, Input, float dt, float sleep, bool left, bool facing,
                bool bubbles, float workstationScale = 1);
};
} // namespace cat
