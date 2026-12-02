#pragma once
#include "math.hpp"
#include <optional>
#include <vector>
#include <cstdint>

namespace cat {
inline float easeOut(float progress) {
    float low = 0, high = 1;
    for (int i = 0; i < 18; i++) {
        float t = (low + high) / 2, s = 1 - t;
        float x = 3 * s * t * t * .58f + t * t * t;
        if (x < progress)
            low = t;
        else
            high = t;
    }
    float t = (low + high) / 2;
    return progress <= 0 ? 0 : progress >= 1 ? 1 : 3 * (1 - t) * t * t + t * t * t;
}
inline float keyframe(float p, std::initializer_list<float> values, std::initializer_list<float> times,
                      bool eased = false) {
    auto v = values.begin(), t = times.begin();
    for (size_t i = 1; i < values.size(); i++)
        if (p <= t[i]) {
            float x = std::clamp((p - t[i - 1]) / (t[i] - t[i - 1]), 0.f, 1.f);
            return lerp(v[i - 1], v[i], eased ? easeOut(x) : x);
        }
    return *(values.end() - 1);
}
struct BubbleFrame {
    V2 anchor, bounds;
    float alpha = 0, scale = 1;
};
inline BubbleFrame animateBubble(V2 anchor, V2 bounds, double age) {
    float p = float(age / .620);
    return {{anchor.x, anchor.y + bounds.y * keyframe(p, {0, .4f, 1.35f}, {0, .15f, 1}, true)},
            bounds,
            keyframe(p, {0, 1, 1, 0}, {0, .15f, .64f, 1}, true),
            keyframe(p, {.8f, 1, 1}, {0, .15f, 1}, true)};
}
struct MusicGlyph {
    V2 center;
    float extent = 0, alpha = 0, scale = 1;
    int symbol = 0;
};
class MusicNotes {
    struct Note {
        V2 start, middle, end;
        float size;
        double born;
        int symbol;
    };
    std::vector<Note> notes;
    double next = 0;
    int pair = 0;

  public:
    void clear() {
        notes.clear();
        next = 0;
    }
    std::vector<MusicGlyph> update(const std::vector<V2> &anchors, bool emitting, double time, float width,
                                   float height) {
        if (emitting && anchors.size() == 2 && time >= next) {
            next = time + .95;
            for (int i = 0; i < 2; i++) {
                float size = std::min(24.f, std::max(12.f, width * (i ? .044f : .040f))),
                      sign = i ? 1.f : -1.f;
                auto point = [&](float x, float y) {
                    return V2{std::clamp(anchors[i].x + sign * size * x, size, width - size),
                              std::clamp(anchors[i].y + size * y, size, height - size)};
                };
                notes.push_back({point(.38f, i ? .34f : .24f), point(1.10f, i ? 1.39f : 1.82f),
                                 point(1.84f, 2.98f), size, time + (i ? .18 : 0), (pair * 2 + i) % 4});
            }
            pair = (pair + 1) % 2;
        }
        notes.erase(
            std::remove_if(notes.begin(), notes.end(), [&](auto &n) { return time - n.born >= 1.36; }),
            notes.end());
        std::vector<MusicGlyph> result;
        for (auto &n : notes) {
            if (time < n.born)
                continue;
            float p = easeOut(float((time - n.born) / 1.36));
            V2 center{keyframe(p, {n.start.x, n.middle.x, n.end.x}, {0, .56f, 1}),
                      keyframe(p, {n.start.y, n.middle.y, n.end.y}, {0, .56f, 1})};
            result.push_back({center, n.size, keyframe(p, {0, 1, 1, 0}, {0, .16f, .63f, 1}),
                              keyframe(p, {.7f, 1, .92f}, {0, .48f, 1}), n.symbol});
        }
        return result;
    }
};
// Positions use the same bottom-left logical coordinate system as SleepIcon.swift.
struct SleepGlyph {
    V2 center;
    float extent = 0, alpha = 0;
};
class SleepIcons {
    std::optional<double> started;
    SleepGlyph glyphs[2];

  public:
    static constexpr double interval = 1.05, duration = 2 * interval;
    static constexpr float finalScale = .42f;
    void clear() {
        started.reset();
        for (auto &glyph : glyphs)
            glyph.alpha = 0;
    }
    std::vector<SleepGlyph> update(std::optional<V2> anchor, double time, float width, float height) {
        if (!anchor || width <= 2 || height <= 2) {
            clear();
            return {};
        }
        if (!started)
            started = time;
        double elapsed = std::max(0., time - *started);
        auto emission = static_cast<uint64_t>(elapsed / interval);
        double age = elapsed - double(emission) * interval;
        float size =
            std::min({(height - 2) / 3.5f, (width - 2) / 1.35f, 30.f, std::max(14.f, width * .065f)});
        V2 travel{size * .62f, size * 2.65f};
        float finalRadius = size * finalScale / 2;
        V2 origin{std::min(width - 1 - travel.x - finalRadius, std::max(1 + size / 2, anchor->x)),
                  std::min(height - 1 - travel.y - finalRadius, std::max(1 + size / 2, anchor->y))};
        auto place = [&](SleepGlyph &glyph, double age) {
            float p = float(age / duration);
            glyph.extent = size * (1 - (1 - finalScale) * p);
            glyph.center = {origin.x + travel.x * p, origin.y + travel.y * p};
            glyph.alpha = std::clamp(std::min(p / .12f, (1 - p) / .76f), 0.f, 1.f);
        };
        place(glyphs[emission % 2], age);
        if (emission > 0)
            place(glyphs[(emission + 1) % 2], age + interval);
        std::vector<SleepGlyph> result;
        for (auto &glyph : glyphs)
            if (glyph.alpha > 0)
                result.push_back(glyph);
        return result;
    }
};

class HoverFade {
    float from = 1, target = 1;
    double started = 0;

  public:
    static constexpr double duration = .18;
    float opacity(double time) const {
        float progress = float(std::clamp((time - started) / duration, 0., 1.));
        // Solve the standard ease-in/ease-out cubic Bézier (0.42,0), (0.58,1).
        float low = 0, high = 1;
        for (int i = 0; i < 18; i++) {
            float t = (low + high) / 2, s = 1 - t;
            float x = 3 * s * s * t * .42f + 3 * s * t * t * .58f + t * t * t;
            if (x < progress)
                low = t;
            else
                high = t;
        }
        float t = (low + high) / 2, eased = 3 * (1 - t) * t * t + t * t * t;
        if (progress == 0)
            eased = 0;
        if (progress == 1)
            eased = 1;
        return lerp(from, target, eased);
    }
    void setHidden(bool hidden, double time) {
        float next = hidden ? 0 : 1;
        if (next == target)
            return;
        from = opacity(time);
        target = next;
        started = time;
    }
    bool hidden() const { return target == 0; }
    bool animating(double time) const { return from != target && time - started < duration; }
};
} // namespace cat
