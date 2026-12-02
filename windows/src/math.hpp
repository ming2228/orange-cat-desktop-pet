#pragma once
#include <algorithm>
#include <array>
#include <cmath>

namespace cat {
constexpr float pi = 3.14159265358979323846f;
struct V2 {
    float x = 0, y = 0;
};
struct V3 {
    float x = 0, y = 0, z = 0;
    V3 operator+(V3 b) const { return {x + b.x, y + b.y, z + b.z}; }
    V3 operator-(V3 b) const { return {x - b.x, y - b.y, z - b.z}; }
    V3 operator*(float s) const { return {x * s, y * s, z * s}; }
    V3 &operator+=(V3 b) {
        *this = *this + b;
        return *this;
    }
};
inline float dot(V3 a, V3 b) {
    return a.x * b.x + a.y * b.y + a.z * b.z;
}
inline V3 cross(V3 a, V3 b) {
    return {a.y * b.z - a.z * b.y, a.z * b.x - a.x * b.z, a.x * b.y - a.y * b.x};
}
inline float length(V3 a) {
    return std::sqrt(dot(a, a));
}
inline V3 normalized(V3 a) {
    float l = length(a);
    return l > 1e-8f ? a * (1 / l) : V3{0, 0, 1};
}
inline float clamp(float x, float m) {
    return std::clamp(x, -m, m);
}
inline float lerp(float a, float b, float t) {
    return a + (b - a) * t;
}
inline float smooth(float x, float a, float b) {
    float t = std::clamp((x - a) / (b - a), 0.f, 1.f);
    return t * t * (3 - 2 * t);
}
inline float damp(float a, float b, float rate, float dt) {
    return lerp(a, b, 1 - std::exp(-rate * dt));
}
struct V4 {
    float x = 0, y = 0, z = 0, w = 0;
};
// Column-major, column vectors: identical to the shared asset and Metal conventions.
struct M4 {
    std::array<float, 16> v{1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1};
    float &at(int r, int c) { return v[c * 4 + r]; }
    float at(int r, int c) const { return v[c * 4 + r]; }
    V3 position() const { return {v[12], v[13], v[14]}; }
    void position(V3 p) {
        v[12] = p.x;
        v[13] = p.y;
        v[14] = p.z;
    }
    V3 point(V3 p) const {
        return {v[0] * p.x + v[4] * p.y + v[8] * p.z + v[12], v[1] * p.x + v[5] * p.y + v[9] * p.z + v[13],
                v[2] * p.x + v[6] * p.y + v[10] * p.z + v[14]};
    }
    M4 operator*(const M4 &b) const {
        M4 m;
        m.v.fill(0);
        for (int c = 0; c < 4; c++)
            for (int r = 0; r < 4; r++)
                for (int k = 0; k < 4; k++)
                    m.at(r, c) += at(r, k) * b.at(k, c);
        return m;
    }
};
inline M4 transform(V3 p = {}, V3 rotation = {}, V3 scale = {1, 1, 1}) {
    M4 x, y, z, s;
    float c = std::cos(rotation.x), n = std::sin(rotation.x);
    x.v = {1, 0, 0, 0, 0, c, n, 0, 0, -n, c, 0, 0, 0, 0, 1};
    c = std::cos(rotation.y);
    n = std::sin(rotation.y);
    y.v = {c, 0, -n, 0, 0, 1, 0, 0, n, 0, c, 0, 0, 0, 0, 1};
    c = std::cos(rotation.z);
    n = std::sin(rotation.z);
    z.v = {c, n, 0, 0, -n, c, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1};
    s.v[0] = scale.x;
    s.v[5] = scale.y;
    s.v[10] = scale.z;
    M4 m = x * y * z * s;
    m.position(p);
    return m;
}
inline M4 inverse(M4 a) {
    M4 out;
    for (int i = 0; i < 4; i++) {
        int pivot = i;
        for (int j = i + 1; j < 4; j++)
            if (std::abs(a.at(j, i)) > std::abs(a.at(pivot, i)))
                pivot = j;
        if (std::abs(a.at(pivot, i)) < 1e-10f)
            return {};
        for (int c = 0; c < 4; c++) {
            std::swap(a.at(i, c), a.at(pivot, c));
            std::swap(out.at(i, c), out.at(pivot, c));
        }
        float d = a.at(i, i);
        for (int c = 0; c < 4; c++) {
            a.at(i, c) /= d;
            out.at(i, c) /= d;
        }
        for (int r = 0; r < 4; r++)
            if (r != i) {
                float f = a.at(r, i);
                for (int c = 0; c < 4; c++) {
                    a.at(r, c) -= f * a.at(i, c);
                    out.at(r, c) -= f * out.at(i, c);
                }
            }
    }
    return out;
}
inline M4 camera(float aspect) {
    V3 eye{2.50f, 4.90f, 9.40f}, dir = normalized(eye - V3{-.04f, 1.48f, .34f});
    V3 right = normalized(cross({0, 1, 0}, dir)), up = cross(dir, right);
    M4 view;
    view.v = {right.x, up.x, dir.x, 0, right.y,          up.y,          dir.y,          0,
              right.z, up.z, dir.z, 0, -dot(right, eye), -dot(up, eye), -dot(dir, eye), 1};
    float h = std::max(2.10f, 2.86f / aspect);
    M4 proj;
    proj.v = {1 / (h * aspect), 0, 0, 0, 0, 1 / h, 0, 0, 0, 0, 1 / (.1f - 45), 0, 0, 0, .1f / (.1f - 45), 1};
    return proj * view;
}
inline M4 armCurve(V3 shoulder, V3 paw, float side) {
    V3 exit = shoulder + V3{.19f * side, -.14f, .23f};
    float len = length(paw - shoulder), b = smooth(len, .08f, .62f);
    V3 wrist = paw + V3{0, .025f * b, -.065f * b + (len < .05f ? .05f : 0)};
    V3 fore = shoulder + (wrist - shoulder) * .72f + V3{.09f * side * b, .10f * b, 0};
    M4 m;
    m.v = {shoulder.x, shoulder.y, shoulder.z, 0, exit.x,  exit.y,  exit.z,  0,
           fore.x,     fore.y,     fore.z,     0, wrist.x, wrist.y, wrist.z, 0};
    return m;
}
struct Q {
    float x = 0, y = 0, z = 0, w = 1;
    Q normalized() const {
        float l = std::sqrt(x * x + y * y + z * z + w * w);
        return l > 1e-9f ? Q{x / l, y / l, z / l, w / l} : Q{};
    }
    Q conjugate() const { return {-x, -y, -z, w}; }
    Q operator*(Q b) const {
        return {w * b.x + x * b.w + y * b.z - z * b.y, w * b.y - x * b.z + y * b.w + z * b.x,
                w * b.z + x * b.y - y * b.x + z * b.w, w * b.w - x * b.x - y * b.y - z * b.z};
    }
    V3 act(V3 v) const {
        auto q = (*this) * Q{v.x, v.y, v.z, 0} * conjugate();
        return {q.x, q.y, q.z};
    }
    M4 matrix(V3 p = {}, V3 s = {1, 1, 1}) const {
        auto q = normalized();
        float x = q.x, y = q.y, z = q.z, w = q.w;
        M4 m;
        m.v = {(1 - 2 * (y * y + z * z)) * s.x,
               2 * (x * y + z * w) * s.x,
               2 * (x * z - y * w) * s.x,
               0,
               2 * (x * y - z * w) * s.y,
               (1 - 2 * (x * x + z * z)) * s.y,
               2 * (y * z + x * w) * s.y,
               0,
               2 * (x * z + y * w) * s.z,
               2 * (y * z - x * w) * s.z,
               (1 - 2 * (x * x + y * y)) * s.z,
               0,
               p.x,
               p.y,
               p.z,
               1};
        return m;
    }
    static Q axis(V3 a, float angle) {
        float s = std::sin(angle / 2);
        return {a.x * s, a.y * s, a.z * s, std::cos(angle / 2)};
    }
    static Q fromMatrix(const M4 &m) {
        V3 a = cat::normalized({m.v[0], m.v[1], m.v[2]}), b = cat::normalized({m.v[4], m.v[5], m.v[6]}),
           c = cat::normalized({m.v[8], m.v[9], m.v[10]});
        float tr = a.x + b.y + c.z;
        Q q;
        if (tr > 0) {
            float s = std::sqrt(tr + 1) * 2;
            q = {(b.z - c.y) / s, (c.x - a.z) / s, (a.y - b.x) / s, .25f * s};
        } else if (a.x > b.y && a.x > c.z) {
            float s = std::sqrt(1 + a.x - b.y - c.z) * 2;
            q = {.25f * s, (b.x + a.y) / s, (c.x + a.z) / s, (b.z - c.y) / s};
        } else if (b.y > c.z) {
            float s = std::sqrt(1 + b.y - a.x - c.z) * 2;
            q = {(b.x + a.y) / s, .25f * s, (c.y + b.z) / s, (c.x - a.z) / s};
        } else {
            float s = std::sqrt(1 + c.z - a.x - b.y) * 2;
            q = {(c.x + a.z) / s, (c.y + b.z) / s, .25f * s, (a.y - b.x) / s};
        }
        return q.normalized();
    }
    static Q turn(V3 from, V3 to) {
        from = cat::normalized(from);
        to = cat::normalized(to);
        float w = 1 + dot(from, to);
        if (w < 1e-6f) {
            auto axis = cat::normalized(std::abs(from.x) > std::abs(from.z) ? V3{-from.y, from.x, 0}
                                                                            : V3{0, -from.z, from.y});
            return {axis.x, axis.y, axis.z, 0};
        }
        auto xyz = cross(from, to);
        return Q{xyz.x, xyz.y, xyz.z, w}.normalized();
    }
    static Q slerp(Q a, Q b, float t) {
        float d = a.x * b.x + a.y * b.y + a.z * b.z + a.w * b.w;
        if (d < 0) {
            b = {-b.x, -b.y, -b.z, -b.w};
            d = -d;
        }
        float l = 1 - t, r = t;
        if (d < .9995f) {
            float theta = std::acos(std::clamp(d, -1.f, 1.f)), s = std::sin(theta);
            l = std::sin((1 - t) * theta) / s;
            r = std::sin(t * theta) / s;
        }
        return Q{a.x * l + b.x * r, a.y * l + b.y * r, a.z * l + b.z * r, a.w * l + b.w * r}.normalized();
    }
};
} // namespace cat
