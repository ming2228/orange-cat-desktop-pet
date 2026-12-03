#include "scene.hpp"
namespace cat {
Pose Motion::update(const Scene &scene, const Scene &keyboard, Input in, float dt, float sleep, bool left,
                    bool facing, bool bubbles, float workstationScale) {
    Pose out;
    auto desk = scene.local(), board = keyboard.local();
    auto &frame = out.frame;
    frame.sleep = sleep;
    frame.closedEyes = smooth(sleep, .35f, .83f) >= .96f;
    float side = left ? 1.f : -1.f;
    int boardIndex = keyboard.slot("keyboard"), pad = scene.slot("mouse pad"), mouse = scene.slot("mouse");
    board[boardIndex] = transform({-side * keyboard.manifest.value("keyboardOffset", .8f), .42f, 1},
                                  {0, facing ? .07f : .07f + pi, 0});
    desk[pad].position({1.42f * side, .42f, 1.02f});
    M4 workstation = transform({0, .42f * (1 - workstationScale), 0}, {},
                               {workstationScale, workstationScale, workstationScale});
    board[boardIndex] = workstation * board[boardIndex];
    desk[pad] = workstation * desk[pad];
    desk[scene.slot("desk")] = workstation * desk[scene.slot("desk")];
    desk[scene.slot("shadow workstation")] = workstation * desk[scene.slot("shadow workstation")];
    age += sleep == 1 ? 0 : dt;
    if (in.protectedInput) {
        mouseTarget = {};
        mouseOffset = {};
        mouseActive = false;
        mouseIdle = 0;
    }
    bool moved = in.dx || in.dy;
    mouseIdle = moved || in.clicks ? 0 : mouseIdle + dt;
    if (moved || in.buttons || in.clicks)
        mouseActive = true;
    bool returning = mouseIdle > .65f && !in.buttons;
    if (moved) {
        mouseTarget.x = clamp(mouseTarget.x - in.dx * .008f, .37f);
        mouseTarget.y = clamp(mouseTarget.y - in.dy * .008f, .30f);
    } else if (returning) {
        mouseTarget.x *= std::exp(-4 * dt);
        mouseTarget.y *= std::exp(-4 * dt);
    }
    mouseOffset.x = damp(mouseOffset.x, mouseTarget.x, 29, dt);
    mouseOffset.y = damp(mouseOffset.y, mouseTarget.y, 29, dt);
    if (returning && std::hypot(mouseOffset.x, mouseOffset.y) <= .015f) {
        mouseOffset = {};
        mouseTarget = {};
        mouseActive = false;
    }
    float x = mouseOffset.x * (left ? -1 : 1), z = mouseOffset.y;
    int mi = left ? 1 : 0, ki = 1 - mi;
    std::set<std::string> keys(in.keys.begin(), in.keys.end());
    keys.insert(in.presses.begin(), in.presses.end());
    int buttons = in.buttons | in.clicks;
    if (!in.presses.empty() || in.clicks) {
        if (age - lastTail >= .36f)
            lastTail = age;
        if (age - lastEar >= .33f)
            lastEar = age;
    }
    for (size_t i = 0; i < board.size(); i++)
        if (!keyboard.parts[i].bubble.empty()) {
            auto &p = keyboard.parts[i];
            float &depth = keyDepth[p.name];
            depth = damp(depth, keys.count(p.name) ? .054f : 0, 35, dt);
            board[i].v[13] -= depth;
        }
    if (bubbles) {
        static const std::map<std::string, std::string> windowsKeyLabels = {
            {"MetaLeft", "Win"}, {"MetaRight", "Win"}, {"AltLeft", "Alt"},      {"AltRight", "Alt"},
            {"ControlLeft", "Ctrl"}, {"ControlRight", "Ctrl"}, {"ContextMenu", "Menu"},
        };
        for (auto &code : in.presses) {
            auto it = keyboard.slots.find(code);
            int i = it == keyboard.slots.end() ? boardIndex : it->second;
            std::string label;
            if (auto mapped = windowsKeyLabels.find(code); mapped != windowsKeyLabels.end())
                label = mapped->second;
            else if (!keyboard.parts[i].bubble.empty())
                label = keyboard.parts[i].bubble;
            else
                label = scene.manifest["bubbleLabels"].value(code, code);
            out.bubbles.push_back({label, i == boardIndex ? board[i].position()
                                                          : board[boardIndex].point(board[i].position())});
        }
    }
    int key = -1;
    for (auto &code : in.keys)
        if (keyboard.slots.count(code))
            key = keyboard.slot(code);
    for (auto &code : in.presses)
        if (keyboard.slots.count(code))
            key = keyboard.slot(code);
    V3 reaches[2] = {paws[0], paws[1]};
    reaches[ki] = key >= 0
                      ? board[boardIndex].point(board[key].position()) + V3{0, .16f * workstationScale, 0}
                      : V3{-side * .56f, .70f, .16f};
    desk[mouse].position({x, 0, z});
    M4 mouseWorld = desk[pad] * desk[mouse];
    V3 contact = vector3(scene.manifest["mouseContact"]);
    float pressedX = 0, count = 0;
    for (int mask : {1, 2, 4}) {
        int i = scene.slot("button" + std::to_string(mask));
        float &d = buttonDepth[mask];
        bool down = buttons & mask;
        d = damp(d, down ? (mask == 4 ? .039f : .031f) : 0, 42, dt);
        desk[i].v[13] -= d;
        if (down) {
            pressedX += desk[i].v[12];
            count++;
        }
        if (bubbles && (in.clicks & mask))
            out.bubbles.push_back({scene.parts[i].bubble, mouseWorld.point(desk[i].position())});
    }
    if (count)
        contact += V3{pressedX * .68f / count, -.031f, .075f};
    reaches[mi] = mouseActive ? mouseWorld.point(contact) : V3{side * .58f, .70f, .16f};
    if (sleep == 0) {
        std::optional<V3> targets[2];
        if (key >= 0)
            targets[ki] = reaches[ki] - V3{0, .105f * workstationScale, 0};
        if (mouseActive)
            targets[mi] = reaches[mi] - V3{0, .122f * workstationScale, 0};
        out.rightTarget = targets[0];
        out.leftTarget = targets[1];
    }
    int bodyI = scene.slot("body"), headI = scene.slot("head"), tailI = scene.slot("tail");
    V3 shoulders[2] = {vector3(scene.manifest["shoulders"][0]), vector3(scene.manifest["shoulders"][1])};
    V3 difference = reaches[ki] - (scene.parts[bodyI].local.position() + shoulders[ki]);
    float stretch = key < 0 ? 0 : smooth(std::hypot(difference.x, difference.z), 1, 2.42f),
          across = clamp((reaches[ki].x - .045f) / 1.65f, 1) * stretch;
    lean = damp(lean, stretch, 9, dt);
    leanSide = damp(leanSide, across, 9, dt);
    float lower = smooth(sleep, .06f, .91f);
    V3 bodyP = scene.parts[bodyI].local.position();
    bodyP.x += .23f * leanSide * (1 - lower);
    M4 body = transform(bodyP, {lerp(.17f * lean, .23f, lower), 0, -.13f * leanSide * (1 - lower)},
                        {1 + .02f * lower, 1 - .26f * lower, 1 + .05f * lower});
    desk[bodyI] = body;
    headTurn = damp(headTurn, x * .27f, 15, dt);
    headPitch = damp(headPitch, .06f * stretch, 18, dt);
    headRoll = damp(headRoll, -.10f * across, 18, dt);
    V3 hp = scene.parts[headI].local.position();
    hp.y += std::sin(age * 2) * .026f;
    float lh = smooth(sleep, .14f, .98f);
    hp += (V3{.04f, 1.76f, .02f} - hp) * lh;
    desk[headI] =
        transform(hp, {lerp(headPitch, .06f, lh), lerp(headTurn, .05f, lh), lerp(headRoll, -.17f, lh)},
                  {.82f, .87f, .86f});
    float flick = twitch(age - lastTail, .36f),
          blink = std::max(0.f, 1 - std::abs(std::fmod(age, 4.6f) - 4.30f) / .115f),
          closed = smooth(sleep, .35f, .83f), em = 1 - smooth(sleep, .18f, .9f);
    for (int i = 0; i < 2; i++) {
        float sign = i == 0 ? -1.f : 1.f, offset = i == 0 ? .8f : 3.9f, sway = std::sin(age * 1.55f + offset),
              idle = twitch(std::fmod(age + offset, 7.1f), .29f),
              tap = twitch(age - lastEar - i * .048f, .26f), pointer = mouseActive ? clamp(x / .45f, 1) : 0;
        ears[i] = damp(ears[i], pointer * (pointer * sign >= 0 ? .14f : .07f), 9, dt);
        int e = scene.slot(i == 0 ? "right ear" : "left ear");
        desk[e] = transform(scene.parts[e].local.position(),
                            {(.025f * sway + .13f * tap - .16f * idle) * em,
                             sign * .17f + (ears[i] + sign * .075f * idle) * em,
                             -sign * .24f + (.018f * sway + sign * (.075f * tap - .13f * idle)) * em},
                            {sign, .88f, 1});
        int eye = scene.slot("eye" + std::to_string(i));
        for (int r = 0; r < 4; r++)
            desk[eye].at(r, 1) *= 1 - std::min(.96f, std::max(.91f * blink, closed));
        if (closed >= .96f)
            desk[eye].v[12] += 100;
    }
    activity = damp(activity, mouseActive || !keys.empty() ? 1 : 0, 5, dt);
    tailPhase += (1.70f + activity * 1.35f) * dt;
    tailLean = damp(tailLean, mouseActive ? clamp(x / .5f, 1) * .10f : 0, 8, dt);
    float settle = smooth(sleep, .24f, .97f);
    desk[tailI] = transform(scene.parts[tailI].local.position(),
                            {.02f * settle,
                             lerp(std::sin(tailPhase) * (.14f + .08f * activity) - tailLean, -.13f, settle),
                             -.58f * settle});
    frame.tailBend = {lerp(std::sin(tailPhase - .6f) * (.46f + .17f * activity) + .34f * flick, .22f, settle),
                      lerp(std::sin(tailPhase * .73f + .78f) * .32f + .78f * flick, .72f, settle),
                      scene.manifest["tailVertexStart"].get<float>(),
                      scene.manifest["tailVertexCount"].get<float>()};
    M4 inv = inverse(body);
    float fold = smooth(sleep, 0, .78f);
    for (int i = 0; i < 2; i++) {
        float rate = i == mi ? 45.f : 31.f, sign = i == 0 ? -1.f : 1.f;
        paws[i] += (reaches[i] - paws[i]) * (1 - std::exp(-rate * dt));
        V3 paw = inv.point(paws[i] + (V3{sign * .30f, .57f, .57f} - paws[i]) * fold),
           direction = paw - shoulders[i];
        desk[scene.slot("paw" + std::to_string(i))] =
            transform(paw, {0,
                            lerp(clamp(std::atan2(direction.x, std::max(.30f, direction.z)) * .30f, .34f),
                                 -sign * .30f, fold),
                            0});
        M4 curve = armCurve(shoulders[i], paw, sign);
        if (i == 0)
            frame.rightArm = curve;
        else
            frame.leftArm = curve;
    }
    out.body = scene.world(desk);
    out.keys = keyboard.world(board);
    return out;
}
} // namespace cat
