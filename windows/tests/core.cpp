#include "platform.hpp"
#include "external.hpp"
#include "effects.hpp"
#include "size_dialog.hpp"
#include "usage_guide.hpp"
#include <iostream>
using namespace cat;
static int passed = 0;
static void expect(bool condition, const char *message) {
    if (!condition)
        throw std::runtime_error(message);
    passed++;
}
int main(int argc, char **argv) {
    try {
        GuideProgress guide;
        guide.record(true, true, true);
        expect(!guide.canFinish(), "Disabled guide cannot finish");
        guide.update(true, true);
        guide.record(true, true, false);
        expect(!guide.keyboardSeen && !guide.mouseSeen, "Foreground activity does not complete onboarding");
        guide.record(true, false, true);
        expect(guide.keyboardSeen && !guide.canFinish(), "Keyboard alone cannot finish onboarding");
        guide.record(false, true, true);
        expect(guide.canFinish(), "Both background devices complete onboarding");
        guide.update(false, false);
        expect(!guide.canFinish() && !guide.keyboardSeen && !guide.mouseSeen,
               "Disabling monitoring clears guide progress");
        guide.update(true, true);
        expect(!guide.canFinish(), "Reenabled monitoring requires fresh background activity");
        expect(parsePetWidth(L"160") == 160 && parsePetWidth(L"1200") == 1200,
               "Size range matches macOS numeric control");
        expect(parsePetWidth(L"  +440 \r\n") == 440, "Trimmed integer input");
        for (auto input : {L"159", L"1201", L"", L"1.5", L"200px", L"1e3", L"9999999999999999"})
            expect(!parsePetWidth(input), "Reject invalid size without changing preference");
        const DialogScreen primaryScreen{{0, 0, 1920, 1080}, {0, 0, 1920, 1040}};
        auto pickerBounds = primaryScreen.centeredBounds({500, 540});
        const RECT pickerExpected{710, 270, 1210, 810};
        expect(EqualRect(&pickerBounds, &pickerExpected), "Picker sits at the screen center");
        const DialogScreen secondaryScreen{{-1920, -120, 0, 960}, {-1880, -120, 0, 960}};
        auto dialogBounds = secondaryScreen.centeredBounds({430, 180});
        const RECT dialogExpected{-1175, 330, -745, 510};
        expect(EqualRect(&dialogBounds, &dialogExpected), "Size dialog centers on a negative-coordinate display");
        auto oversize = primaryScreen.centeredBounds({3000, 2000});
        expect(EqualRect(&oversize, &primaryScreen.workArea), "Oversized dialogs fit the work area");
        auto bubble = animateBubble({50, 60}, {30, 23}, .620 * .15);
        expect(std::abs(bubble.alpha - 1) < .0001f && std::abs(bubble.scale - 1) < .0001f &&
                   std::abs(bubble.anchor.y - (60 + 23 * .4f)) < .001f,
               "Bubble reaches macOS first keyframe at 15 percent");
        expect(animateBubble({50, 60}, {30, 23}, .620).alpha == 0, "Bubble expires after 620 milliseconds");
        MusicNotes notes;
        auto firstNotes = notes.update({{100, 100}, {300, 100}}, true, 10, 440, 360);
        expect(firstNotes.size() == 1 && firstNotes[0].alpha == 0, "Music pair starts with staggered notes");
        expect(notes.update({{100, 100}, {300, 100}}, true, 10.2, 440, 360).size() == 2,
               "Second music note begins after 180 ms");
        expect(notes.update({{100, 100}, {300, 100}}, false, 10.3, 440, 360).size() == 2,
               "Music notes finish floating when sound stops");
        notes.clear();
        expect(notes.update({}, false, 11, 440, 360).empty(), "Hidden headphones clear music notes");
        expect(keyCode(17, 0, 'W') == "KeyW", "W scan code");
        expect(keyCode(0, 0, VK_F8) == "F8", "Resolve keyboard events without a scan code");
        expect(keyCode(0, RI_KEY_E0, VK_F8) == "F8",
               "Missing-scan-code mapping uses the resolved extended prefix");
        expect(keyCode(0, 0, VK_UP) == "ArrowUp",
               "Preserve extended keys when resolving a missing scan code");
        RawMouseMotion mouse;
        RECT primary{0, 0, 1920, 1080}, desktop{-1920, -100, 1920, 1080};
        auto movement = mouse.update(MOUSE_MOVE_ABSOLUTE | MOUSE_VIRTUAL_DESKTOP, 0, 0, primary, desktop);
        expect(movement.x == 0 && movement.y == 0, "Absolute mouse establishes a baseline");
        mouse.update(0, 0, 0, primary, desktop);
        movement = mouse.update(MOUSE_MOVE_ABSOLUTE | MOUSE_VIRTUAL_DESKTOP, 65535, 65535, primary, desktop);
        expect(movement.x == 3839 && movement.y == 1179,
               "Button-only packets preserve absolute mouse position");
        movement = mouse.update(0, 10, -7, primary, desktop);
        expect(movement.x == 10 && movement.y == -7, "Relative mouse deltas remain physical");
        movement = mouse.update(MOUSE_MOVE_ABSOLUTE, 32768, 32768, primary, desktop);
        expect(movement.x == 0 && movement.y == 0, "Switching input modes starts a new baseline");
        expect(keyCode(28, 0, VK_RETURN) == "Enter", "Main enter");
        expect(keyCode(28, RI_KEY_E0, VK_RETURN) == "NumpadEnter", "Numpad enter");
        expect(keyCode(75, 0, VK_LEFT) == "Numpad4", "Numpad physical key");
        expect(keyCode(75, RI_KEY_E0, VK_LEFT) == "ArrowLeft", "Arrow physical key");
        expect(keyCode(29, RI_KEY_E0, VK_CONTROL) == "ControlRight", "Right control");
        RawKeyboardState rawKeys;
        HANDLE firstKeyboard = reinterpret_cast<HANDLE>(1), secondKeyboard = reinterpret_cast<HANDLE>(2);
        const auto capsLock = keyCode(58, 0, VK_CAPITAL);
        expect(capsLock == "CapsLock" && rawKeys.press(firstKeyboard, capsLock), "Caps Lock make reports a press");
        expect(!rawKeys.press(firstKeyboard, capsLock) && rawKeys.contains(capsLock),
               "Caps Lock repeats preserve the hold");
        expect(!rawKeys.press(secondKeyboard, capsLock) && !rawKeys.release(firstKeyboard, capsLock) &&
                   rawKeys.contains(capsLock),
               "A second keyboard holds Caps Lock after the first releases it");
        rawKeys.removeDevice(secondKeyboard);
        expect(!rawKeys.contains(capsLock), "Unplugging the last keyboard holding Caps Lock releases it");
        expect(rawKeys.press(firstKeyboard, capsLock) && rawKeys.release(firstKeyboard, capsLock) &&
                   !rawKeys.contains(capsLock),
               "Caps Lock follows physical make and break on both toggle states");
        RECT screen{0, 0, 1920, 1080}, work{0, 0, 1920, 1040};
        expect(isFullScreenBounds(screen, screen, work), "Fullscreen recognized");
        expect(!isFullScreenBounds(work, screen, work), "Maximized window is not fullscreen");
        expect(!isFullScreenBounds({100, 100, 800, 600}, screen, work), "Normal window");
        expect(isFullScreenBounds({-1920, 0, 0, 1080}, {-1920, 0, 0, 1080}, {-1920, 0, 0, 1040}),
               "Negative-coordinate monitor");
        expect(!isFullScreenBounds(screen, {1920, 0, 3840, 1080}, {1920, 0, 3840, 1040}),
               "Other monitor is independent");
        auto visible = Visibility::decide(true, true, true, false, false, true, false, false);
        expect(!visible.visible && visible.autoHidden, "Fullscreen hides pet");
        visible = Visibility::decide(true, true, false, false, false, true, false, false);
        expect(visible.visible && visible.pointerThrough, "Exit fullscreen restores through mode");
        visible = Visibility::decide(false, true, false, false, false, true, false, false);
        expect(!visible.visible, "Manual hide remains hidden");
        visible = Visibility::decide(true, false, true, false, false, false, false, false);
        expect(visible.visible && !visible.pointerThrough, "Fullscreen toggle disabled");
        visible = Visibility::decide(true, true, true, false, false, true, true, false);
        expect(visible.visible && !visible.pointerThrough, "Editing permits dragging");
        visible = Visibility::decide(false, true, true, true, true, true, true, false);
        expect(visible.visible && !visible.hoverHidden && !visible.pointerThrough,
               "Dragging temporarily reveals a manually hidden pet");
        visible = Visibility::decide(true, false, false, false, false, false, true, true);
        expect(!visible.visible, "Lock overrides editing");
        visible = Visibility::decide(true, false, false, true, true, true, false, false);
        expect(visible.visible && visible.hoverHidden && visible.pointerThrough,
               "Hover keeps the HWND shown and click-through while fading");
        visible = Visibility::decide(true, false, false, true, true, false, false, false);
        expect(visible.visible && !visible.hoverHidden, "Hover fade requires click-through");
        visible = Visibility::decide(true, false, false, true, true, true, true, false);
        expect(visible.visible && !visible.hoverHidden && !visible.pointerThrough,
               "Editing disables hover fade");
        visible = Visibility::decide(false, false, false, true, false, true, false, false);
        expect(!visible.visible && !visible.hoverHidden, "Pointer leaving does not undo manual hide");
        HoverFade fade;
        fade.setHidden(true, 10);
        expect(fade.opacity(10) == 1 && fade.animating(10), "Hover fade starts from visible opacity");
        expect(fade.opacity(10.045) > fade.opacity(10.09) && fade.opacity(10.09) > fade.opacity(10.135),
               "Hover opacity changes continuously instead of hiding instantly");
        expect(std::abs(fade.opacity(10.09) - .5f) < .001f, "Hover fade reaches intermediate opacity");
        expect(fade.opacity(10.181) == 0 && !fade.animating(10.181), "Hover fade completes in 0.18 seconds");
        fade.setHidden(false, 11);
        expect(fade.opacity(11) == 0 && fade.opacity(11.09) > .49f && fade.opacity(11.181) == 1,
               "Pointer exit fades back in");
        fade.setHidden(true, 12);
        float partial = fade.opacity(12.06);
        fade.setHidden(false, 12.06);
        expect(std::abs(fade.opacity(12.06) - partial) < 1e-5f && fade.opacity(12.10) > partial,
               "Rapid pointer reversal resumes from current opacity");
        SleepIcons icons;
        icons.update(V2{310, 210}, 10, 440, 360);
        auto first = icons.update(V2{310, 210}, 10.36, 440, 360);
        expect(first.size() == 1 && first[0].alpha == 1, "Sleep artwork emits one image first");
        auto later = icons.update(V2{310, 210}, 11.42, 440, 360);
        expect(later.size() == 2, "Sleep artwork emits its second image after 1.05 seconds");
        expect(later[0].center.y > first[0].center.y && later[0].extent < first[0].extent &&
                   later[0].alpha > 0 && later[0].alpha < 1,
               "Sleep image rises, shrinks and fades with macOS parameters");
        bool contained = true, separated = true;
        for (auto size : {V2{440, 360}, V2{160, 131}, V2{400, 84}}) {
            icons.clear();
            icons.update(V2{size.x - 2, size.y - 2}, 0, size.x, size.y);
            for (int i = 1; i <= 90; i++) {
                auto frames = icons.update(V2{size.x - 2, size.y - 2}, i / 15., size.x, size.y);
                contained &= !frames.empty();
                for (auto &f : frames)
                    contained &= f.center.x - f.extent / 2 >= 0 && f.center.y - f.extent / 2 >= 0 &&
                                 f.center.x + f.extent / 2 <= size.x && f.center.y + f.extent / 2 <= size.y;
                if (frames.size() == 2)
                    separated &= std::abs(frames[0].center.x - frames[1].center.x) >=
                                     (frames[0].extent + frames[1].extent) / 2 ||
                                 std::abs(frames[0].center.y - frames[1].center.y) >=
                                     (frames[0].extent + frames[1].extent) / 2;
            }
        }
        expect(contained, "Sleep images stay inside normal, small and short windows");
        expect(separated, "Sleep images never overlap");
        expect(icons.update({}, 6.1, 440, 360).empty(), "Waking clears both sleep images");
        auto restarted = icons.update(V2{310, 210}, 20, 440, 360);
        expect(restarted.empty() && icons.update(V2{310, 210}, 20.36, 440, 360).size() == 1,
               "Sleeping again restarts the image emission clock");
        WakeInput wake;
        Input tap;
        tap.keys = {"KeyW"};
        tap.presses = {"KeyW"};
        tap.buttons = tap.clicks = 1;
        expect(!wake.filter(tap, false).active(), "Wake input is suppressed");
        Input held;
        held.keys = {"KeyW"};
        held.buttons = 1;
        expect(!wake.filter(held, true).active(), "Held wake key remains suppressed");
        Input fresh = held;
        fresh.keys.push_back("KeyA");
        fresh.presses = {"KeyA"};
        fresh.dx = 5;
        fresh.buttons = 3;
        fresh.clicks = 2;
        auto filtered = wake.filter(fresh, true);
        expect(filtered.keys == std::vector<std::string>{"KeyA"} && filtered.buttons == 2 && filtered.dx == 5,
               "Fresh inputs survive wake suppression");
        wake.filter({}, true);
        expect(wake.filter(tap, true).active(), "Released wake key can be pressed again");
        M4 a = transform({1, 2, 3}, {.2f, .4f, .6f}, {2, 3, 4});
        V3 original{.4f, .8f, 1.2f};
        expect(length(inverse(a).point(a.point(original)) - original) < 1e-4f,
               "Matrix conventions and inverse");
        fs::path assets = argc > 1 ? fs::path(argv[1]) : fs::path("../assets/orange-cat");
        auto scene = Scene::load(assets, "scene"), keyboard = Scene::load(assets, "keyboard-64");
        Motion idleMotion, activeMotion;
        auto idle = idleMotion.update(scene, keyboard, {}, 1.f / 30, 0, false, false, true);
        Input shortTap;
        shortTap.presses = {"KeyW"};
        auto active = activeMotion.update(scene, keyboard, shortTap, 1.f / 30, 0, false, false, true);
        int key = keyboard.slot("KeyW");
        expect(active.keys[key].position().y < idle.keys[key].position().y,
               "Short tap depresses key without held state");
        expect(active.bubbles.size() == 1, "Short tap emits bubble");
        expect(active.body[scene.slot("paw1")].v != idle.body[scene.slot("paw1")].v, "Short tap moves paw");
        auto sleep = idleMotion.update(scene, keyboard, {}, 1, 1, false, false, false);
        expect(sleep.frame.closedEyes == 1, "Sleep closes eyes");
        expect(sleep.body[scene.slot("head")].position().y < idle.body[scene.slot("head")].position().y,
               "Sleep lowers head");
        Input shortcut;
        shortcut.presses = {keyCode(91, RI_KEY_E0, VK_LWIN), keyCode(92, RI_KEY_E0, VK_RWIN),
                            keyCode(56, 0, VK_MENU), keyCode(56, RI_KEY_E0, VK_MENU),
                            "ControlLeft", "ControlRight", "ContextMenu", "ShiftLeft", "KeyW", "PrintScreen"};
        const std::vector<std::string> shortcutLabels = {
            "Win", "Win", "Alt", "Alt", "Ctrl", "Ctrl", "Menu", "Shift", "W", "Print Screen",
        };
        for (auto type : {"64", "mac", "84", "87", "100", "104", "108"}) {
            auto k = Scene::load(assets, std::string("keyboard-") + type);
            expect(k.slots.count("KeyW") && k.slots.count("keyboard"), "All keyboard assets valid");
            Motion shortcutMotion;
            auto pose = shortcutMotion.update(scene, k, shortcut, 1.f / 30, 0, false, false, true);
            std::vector<std::string> labels;
            for (const auto &b : pose.bubbles)
                labels.push_back(b.label);
            expect(labels == shortcutLabels, "Windows bubble labels match even for keys missing from the layout");
        }
        auto example = assets.parent_path().parent_path() / "examples" / "cream-bunny-model";
        ExternalPet pet(example);
        expect(!pet.primitives.empty() && !pet.palette.empty(), "Native GLB import");
        auto resting = pet.palette;
        V3 target = pet.contactPosition(false) + V3{-.15f, .08f, .10f};
        for (int i = 0; i < 120; i++)
            pet.update(target, {}, 1.f / 60, 0, false);
        expect(length(pet.contactPosition(false) - target) < .015f, "External palm reaches target");
        for (int i = 0; i < 120; i++)
            pet.update({}, {}, 1.f / 60, 0, false);
        auto awake = pet.palette;
        pet.update({}, {}, 0, 1, false);
        bool changed = false;
        for (size_t i = 0; i < awake.size(); i++)
            changed |= awake[i].v != pet.palette[i].v;
        expect(changed, "External sleep animation changes skeleton pose");
        pet.update({}, {}, 0, 0, false);
        bool finite = true;
        for (auto &m : pet.palette)
            for (float v : m.v)
                finite = finite && std::isfinite(v);
        expect(finite, "Finite external joint transforms");
        ExternalPet dog(assets.parent_path() / "yellow-dog");
        expect(dog.armCurves().has_value() && !pet.armCurves(), "Only authored models use curve-driven forelimbs");
        expect(std::count_if(dog.primitives.begin(), dog.primitives.end(), [](const auto &primitive) {
                   return primitive.curveArm != CurveArm::none;
               }) == 2,
               "Yellow Dog defines both curve-driven forelimbs");
        expect(std::any_of(dog.primitives.begin(), dog.primitives.end(), [](const auto &primitive) {
                   return primitive.surface.flags & Surface::preservesColor;
               }),
               "Yellow Dog imports authored color preservation");
        expect(dog.components.empty() && !dog.observesMusic() && !dog.musicNotePositions(),
               "Yellow Dog accessories start hidden");
        dog.toggleComponent("helmet");
        expect(!dog.observesMusic(), "Helmet does not enable music monitoring");
        dog.toggleComponent("headphones");
        auto anchors = dog.musicNotePositions();
        expect(dog.components.size() == 2 && dog.observesMusic() && anchors &&
                   length((*anchors)[0] - (*anchors)[1]) > .1f, "Headphones provide two independent note anchors");
        auto checkPaws = [&](const Pose &pose, float sleepProgress) {
            const std::array paws{pose.body[scene.slot("paw0")], pose.body[scene.slot("paw1")]};
            dog.update(pose.rightTarget, pose.leftTarget, 1.f / 30, sleepProgress, false, &paws);
            for (int i = 0; i < 2; i++) {
                const auto &curve = (*dog.armCurves())[i];
                const V3 shoulder{curve.v[0], curve.v[1], curve.v[2]};
                const auto expected = armCurve(shoulder, paws[i].position(), i == 0 ? -1.f : 1.f);
                expect(length(curve.position() - expected.position()) < .0001f,
                       "Yellow Dog forelimb runs into the animated paw");
            }
        };
        checkPaws(active, 0);
        checkPaws(sleep, 1);
        auto sleepingAnchors = dog.musicNotePositions();
        expect(sleepingAnchors && length((*anchors)[0] - (*sleepingAnchors)[0]) > .05f,
               "Note anchors follow the animated head");
        dog.toggleComponent("headphones");
        expect(!dog.observesMusic() && !dog.musicNotePositions(), "Hiding the headphones clears note anchors");
        M4 rotated = Q::axis({0, 1, 0}, .4f).matrix({1, 2, 3}, {2, 2, 2});
        expect(length(Q::fromMatrix(rotated).act({1, 0, 0}) - Q::axis({0, 1, 0}, .4f).act({1, 0, 0})) < 1e-5f,
               "Quaternion matrix round trip");
        std::cout << "PASS " << passed << " checks\n";
        return 0;
    } catch (const std::exception &e) {
        std::cerr << "FAIL: " << e.what() << "\n";
        return 1;
    }
}
