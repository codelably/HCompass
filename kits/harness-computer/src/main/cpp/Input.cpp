#include <napi/native_api.h>
#include <database/pasteboard/oh_pasteboard.h>
#include <multimodalinput/oh_input_manager.h>
#include <multimodalinput/oh_key_code.h>
#include <window_manager/oh_window.h>
#include <window_manager/oh_display_manager.h>
#include <pthread.h>
#include <stdint.h>
#include <cstring>
#include <cstdlib>
#include <time.h>

namespace {
// Input authorization belongs to the process. Do not share an existing grant or cancel another request.
pthread_mutex_t mutex = PTHREAD_MUTEX_INITIALIZER;
struct Guard {
    Guard() { pthread_mutex_lock(&mutex); }
    ~Guard() { pthread_mutex_unlock(&mutex); }
    Guard(const Guard &) = delete;
    Guard &operator=(const Guard &) = delete;
};
uint32_t sequence = 0;
uint32_t owner = 0;
napi_env ownerEnv = nullptr;
bool consumed = false;
int32_t navigationTarget = 0;
uint32_t remaining = 0;
// Selection leases bind at most two locally resolved windows, with a single shared action budget.
bool selection = false;
bool formInput = false;
int centerPhase = 0;
bool centerFind = false;
int32_t centerWidth = 0, centerHeight = 0;
uint32_t centerDock = 0;
int32_t secondTarget = 0;
WindowManager_Rect navigationRects[2]{};
int64_t expires = 0;

// A single reviewed field is paced by ArkTS. Nothing supplied to NextField can
// extend the sequence, change the target or replace an approved key.
struct PendingField {
    int32_t target = 0;
    WindowManager_Rect rect{};
    char label[241]{};
    int keys[40]{};
    size_t index = 0, length = 0;
    uint32_t revision = 0;
    int32_t fieldX = -1, fieldY = -1;
    int64_t until = 0;
};
PendingField pending{};

// One immutable, display-relative gesture. Pace moves from ArkTS so that cancel
// and permission callbacks can still run between touch events.
struct PendingDrag {
    int32_t target = 0;
    int32_t x = 0, y = 0, endX = 0, endY = 0;
    int step = 0;
    int64_t until = 0;
};
PendingDrag drag{};
int EndDrag(bool complete = false);

int64_t MonotonicMillis()
{
    timespec ts{};
    if (clock_gettime(CLOCK_MONOTONIC, &ts) != 0) return -1;
    return int64_t(ts.tv_sec) * 1000 + ts.tv_nsec / 1000000;
}
WindowManager_WindowProperties original{};

napi_value Number(napi_env env, int32_t value)
{
    napi_value out;
    napi_create_int32(env, value, &out);
    return out;
}

bool Args(napi_env env, napi_callback_info info, int32_t *values, size_t count)
{
    napi_value args[9];
    size_t n = count;
    if (napi_get_cb_info(env, info, &n, args, nullptr, nullptr) != napi_ok || n != count) return false;
    for (size_t i = 0; i < count; ++i) {
        double number;
        if (napi_get_value_double(env, args[i], &number) != napi_ok ||
            napi_get_value_int32(env, args[i], &values[i]) != napi_ok || number != values[i]) return false;
    }
    return true;
}

int32_t Status()
{
    Input_InjectionStatus status = UNAUTHORIZED;
    return OH_Input_QueryAuthorizedStatus(&status) == INPUT_SUCCESS ? static_cast<int32_t>(status) : -1;
}

// The callback carries no generation number. Only fresh status queries can authorize a dispatch.
void Notify(Input_InjectionStatus) {}

bool ReadWindow(int32_t id, WindowManager_WindowProperties &p)
{
    return id > 0 && OH_WindowManager_GetWindowProperties(id, &p) == 0 && p.id == static_cast<uint32_t>(id) &&
        !p.isPrivacyMode && p.focusable && p.touchable && p.displayId <= INT32_MAX;
}

void CloseAuthorization(void *env)
{
    Guard guard;
    if (owner && ownerEnv == env) {
        EndDrag();
        pending = {};
        owner = 0;
        ownerEnv = nullptr;
        OH_Input_CancelInjection();
    }
}

napi_value Begin(napi_env env, napi_callback_info info, bool navigation, bool select = false, bool center = false, bool form = false)
{
    int32_t ids[3]{};
    if (!Args(env, info, ids, select ? 3 : (navigation || center ? 2 : 1)) ||
        (center && ids[1] != 0 && ids[1] != 1) ||
        (select && (ids[2] < 0 || ids[2] == ids[0] || ids[2] == ids[1])) ||
        (navigation && (ids[1] <= 0 || ids[1] == ids[0]))) return Number(env, -1);
    Guard guard;
    if (owner || Status() != UNAUTHORIZED) return Number(env, -2);
    if (!ReadWindow(ids[0], original)) return Number(env, -3);
    int32_t result = OH_Input_RequestInjection(Notify);
    if (result != INPUT_SUCCESS) return Number(env, -result);
    if (++sequence > INT32_MAX) sequence = 1;
    owner = sequence;
    ownerEnv = env;
    // A navigation grant cannot be reused by keyboard, toolbar or host controls.
    consumed = navigation || center;
    centerPhase = center ? 1 : 0;
    selection = select;
    formInput = form;
    centerFind = center && ids[1] == 1;
    navigationTarget = navigation ? ids[1] : 0;
    secondTarget = ids[2];
    navigationRects[0] = {};
    navigationRects[1] = {};
    remaining = navigation ? 8 : 0;
    expires = MonotonicMillis() + 120000;
    return Number(env, owner);
}

napi_value Request(napi_env env, napi_callback_info info)
{
    return Begin(env, info, false);
}

napi_value RequestDesktop(napi_env env, napi_callback_info info)
{
    return Begin(env, info, true, true, false, true);
}

napi_value RequestDesktopCenter(napi_env env, napi_callback_info info)
{
    return Begin(env, info, false, false, true, true);
}

napi_value RequestCenter(napi_env env, napi_callback_info info)
{
    return Begin(env, info, false, false, true);
}

napi_value RequestNavigation(napi_env env, napi_callback_info info)
{
    return Begin(env, info, true);
}

napi_value RequestSelection(napi_env env, napi_callback_info info)
{
    return Begin(env, info, true, true);
}

napi_value Query(napi_env env, napi_callback_info info)
{
    int32_t id;
    if (!Args(env, info, &id, 1)) return Number(env, -1);
    Guard guard;
    return Number(env, owner && ownerEnv == env && id == owner ? Status() : -1);
}

napi_value Revoke(napi_env env, napi_callback_info info)
{
    int32_t id;
    if (!Args(env, info, &id, 1)) return Number(env, -1);
    Guard guard;
    if (!owner || ownerEnv != env || id != owner) return Number(env, -1);
    const int released = EndDrag();
    pending = {};
    owner = 0;
    ownerEnv = nullptr;
    OH_Input_CancelInjection();
    return Number(env, released ? -1 : Status());
}

bool Same(const WindowManager_Rect &a, const WindowManager_Rect &b)
{
    return a.posX == b.posX && a.posY == b.posY && a.width == b.width && a.height == b.height;
}

bool Contains(const WindowManager_Rect &rect, int32_t x, int32_t y)
{
    return x >= rect.posX && y >= rect.posY &&
        int64_t(x) - rect.posX < rect.width && int64_t(y) - rect.posY < rect.height;
}

// Reject a covered point, a missing layout or an ambiguous stack of identical rectangles.
bool Exposed(int32_t x, int32_t y)
{
    WindowManager_Rect *list = nullptr;
    size_t count = 0;
    if (OH_WindowManager_GetAllWindowLayoutInfoList(original.displayId, &list, &count) != 0 || !list) return false;
    bool found = false;
    for (size_t i = 0; i < count; ++i) {
        if (!Contains(list[i], x, y)) continue;
        if (!found && !Same(list[i], original.windowRect)) break;
        if (Same(list[i], original.windowRect)) {
            if (found) { found = false; break; }
            found = true;
        }
    }
    OH_WindowManager_ReleaseAllWindowLayoutInfoList(list);
    return found;
}

bool ModifiersReleased()
{
    Input_KeyState *state = OH_Input_CreateKeyState();
    if (!state) return false;
    const int keys[] = {KEYCODE_CTRL_LEFT, KEYCODE_CTRL_RIGHT, KEYCODE_ALT_LEFT, KEYCODE_ALT_RIGHT,
        KEYCODE_SHIFT_LEFT, KEYCODE_SHIFT_RIGHT, KEYCODE_META_LEFT, KEYCODE_META_RIGHT};
    bool ok = true;
    for (int key : keys) {
        OH_Input_SetKeyCode(state, key);
        if (OH_Input_GetKeyState(state) != INPUT_SUCCESS || OH_Input_GetKeyPressed(state) != KEY_RELEASED) {
            ok = false;
            break;
        }
    }
    OH_Input_DestroyKeyState(&state);
    return ok;
}

// A nonzero error after a down event is uncertain. Always pair it with an up, never repeat a down.
int32_t Click(int32_t x, int32_t y, int32_t target)
{
    auto *event = OH_Input_CreateMouseEvent();
    if (!event) return -1;
    if (target > 0) OH_Input_SetMouseEventWindowId(event, target);
    OH_Input_SetMouseEventDisplayId(event, original.displayId);
    OH_Input_SetMouseEventDisplayX(event, x);
    OH_Input_SetMouseEventDisplayY(event, y);
    OH_Input_SetMouseEventButton(event, MOUSE_BUTTON_LEFT);
    OH_Input_SetMouseEventAction(event, MOUSE_ACTION_BUTTON_DOWN);
    int32_t down = OH_Input_InjectMouseEvent(event);
    OH_Input_SetMouseEventAction(event, MOUSE_ACTION_BUTTON_UP);
    int32_t up = OH_Input_InjectMouseEvent(event);
    OH_Input_DestroyMouseEvent(&event);
    return down || up ? 1 : 0;
}

constexpr int DRAG_STEPS = 12;
int DragEvent(int action)
{
    auto *event = OH_Input_CreateTouchEvent();
    if (!event) return -1;
    // Let the window manager capture the verified press and follow it beyond
    // the original rectangle. Retargeting each move to the content loses drags.
    OH_Input_SetTouchEventActionTime(event, MonotonicMillis() * 1000);
    OH_Input_SetTouchEventDisplayId(event, original.displayId);
    OH_Input_SetTouchEventDisplayX(event, drag.x + (drag.endX - drag.x) * drag.step / DRAG_STEPS);
    OH_Input_SetTouchEventDisplayY(event, drag.y + (drag.endY - drag.y) * drag.step / DRAG_STEPS);
    OH_Input_SetTouchEventFingerId(event, 0);
    OH_Input_SetTouchEventAction(event, action);
    const int status = OH_Input_InjectTouchEvent(event);
    OH_Input_DestroyTouchEvent(&event);
    return status;
}

int EndDrag(bool complete)
{
    if (!drag.target) return 0;
    int status = DragEvent(complete ? TOUCH_ACTION_UP : TOUCH_ACTION_CANCEL);
    drag = {};
    return status;
}

napi_value NextDrag(napi_env env, napi_callback_info info)
{
    int32_t id;
    if (!Args(env, info, &id, 1)) return Number(env, -1);
    Guard guard;
    if (!owner || ownerEnv != env || owner != id || !drag.target) return Number(env, -1);
    const auto now = MonotonicMillis();
    if (now < 0 || now >= drag.until || now >= expires || Status() != AUTHORIZED || !ModifiersReleased()) {
        EndDrag();
        return Number(env, 1);
    }
    if (drag.step == DRAG_STEPS) return Number(env, EndDrag(true) ? 1 : 0);
    ++drag.step;
    if (DragEvent(TOUCH_ACTION_MOVE)) {
        EndDrag();
        return Number(env, 1);
    }
    return Number(env, 5);
}

// A separate, ordered grant. Neither the window input nor the keyboard API can
// consume it. A failed attempt is terminal, including partial down/up delivery.
napi_value CenterClick(napi_env env, napi_callback_info info, bool opening)
{
    int32_t args[5];
    if (!Args(env, info, args, 5)) return Number(env, -1);
    Guard guard;
    if (!owner || ownerEnv != env || owner != args[0] || centerPhase != (opening ? 1 : 2)) return Number(env, -1);
    centerPhase = 0;
    const int32_t x = args[1], y = args[2], width = args[3], height = args[4];
    const auto time = MonotonicMillis();
    if (time < 0 || time >= expires || width < 800 || height < 600 || width > 16384 || height > 16384 ||
        (opening ? (x < width / 10 || x > 3 * width / 4 || y <= 9 * height / 10 || y >= height) :
         (width != centerWidth || height != centerHeight || x < width / 20 || x > 19 * width / 20 ||
          y < height / 8 || y >= 17 * height / 20))) return Number(env, -2);
    WindowManager_WindowProperties current{};
    if (!ReadWindow(original.id, current) || current.displayId != original.displayId ||
        !Same(current.windowRect, original.windowRect) || !ModifiersReleased() || Status() != AUTHORIZED) return Number(env, -3);
    WindowManager_Rect *list = nullptr;
    size_t count = 0;
    if (OH_WindowManager_GetAllWindowLayoutInfoList(original.displayId, &list, &count) != 0 || !list)
        return Number(env, -4);
    bool dock = false;
    for (size_t i = 0; i < count; ++i) {
        const auto &r = list[i];
        // On the full-screen launcher the OS exposes only the dock and,
        // optionally, the input method indicator immediately above it.
        if (!opening && i + 1 < count) {
            if (count != 2 || r.height > height / 12 || r.width > width / 4 ||
                int64_t(r.posY) + r.height != list[1].posY || Contains(r, x, y)) break;
            continue;
        }
        if (opening && !Contains(r, x, y)) continue;
        dock = r.posX == 0 && r.width == width && r.height >= 36 && r.height <= height / 8 &&
            int64_t(r.posY) + r.height == height && (opening ?
                std::abs(y - r.posY - int32_t(r.height) / 2) <= 4 : r.height == centerDock);
        if (opening && dock) {
            centerWidth = width;
            centerHeight = height;
            centerDock = r.height;
        }
        break;
    }
    OH_WindowManager_ReleaseAllWindowLayoutInfoList(list);
    if (!dock) return Number(env, -4);
    const int result = Click(x, y, -1);
    if (!result) centerPhase = opening ? 2 : (centerFind ? 3 : 0);
    return Number(env, result);
}

napi_value OpenCenter(napi_env env, napi_callback_info info)
{
    return CenterClick(env, info, true);
}

napi_value ChooseCenter(napi_env env, napi_callback_info info)
{
    return CenterClick(env, info, false);
}

// Only a launch-and-find grant can continue. Bind once to a locally
// verified window, with the two launcher clicks already charged.
napi_value BindLaunched(napi_env env, napi_callback_info info)
{
    int32_t args[2];
    if (!Args(env, info, args, 2)) return Number(env, -1);
    Guard guard;
    if (!owner || ownerEnv != env || owner != args[0] || centerPhase != 3) return Number(env, -1);
    centerPhase = 0;
    const auto time = MonotonicMillis();
    if (time < 0 || time >= expires || args[1] <= 0 || args[1] == original.id || Status() != AUTHORIZED)
        return Number(env, -2);
    navigationTarget = args[1];
    selection = true;
    remaining = 6;
    return Number(env, 0);
}
// One bounded wheel gesture. A partial gesture is uncertain and must never be replayed.
int32_t Wheel(int32_t x, int32_t y, int32_t target, bool down, bool large)
{
    auto *event = OH_Input_CreateMouseEvent();
    if (!event) return -1;
    OH_Input_SetMouseEventWindowId(event, target);
    OH_Input_SetMouseEventDisplayId(event, original.displayId);
    OH_Input_SetMouseEventDisplayX(event, x);
    OH_Input_SetMouseEventDisplayY(event, y);
    OH_Input_SetMouseEventButton(event, MOUSE_BUTTON_NONE);
    OH_Input_SetMouseEventAxisType(event, MOUSE_AXIS_SCROLL_VERTICAL);
    OH_Input_SetMouseEventAxisValue(event, 0.0f);
    OH_Input_SetMouseEventAction(event, MOUSE_ACTION_AXIS_BEGIN);
    int32_t first = OH_Input_InjectMouseEvent(event);
    const double magnitude = large ? 240.0 : 120.0;
    OH_Input_SetMouseEventAxisValue(event, down ? magnitude : -magnitude);
    OH_Input_SetMouseEventAction(event, MOUSE_ACTION_AXIS_UPDATE);
    int32_t update = first ? -1 : OH_Input_InjectMouseEvent(event);
    OH_Input_SetMouseEventAxisValue(event, 0.0f);
    OH_Input_SetMouseEventAction(event, MOUSE_ACTION_AXIS_END);
    int32_t last = OH_Input_InjectMouseEvent(event);
    OH_Input_DestroyMouseEvent(&event);
    return first || update || last ? 1 : 0;
}

int32_t Arrow(bool right)
{
    auto *event = OH_Input_CreateKeyEvent();
    if (!event) return -1;
    OH_Input_SetKeyEventWindowId(event, original.id);
    OH_Input_SetKeyEventDisplayId(event, original.displayId);
    OH_Input_SetKeyEventKeyCode(event, right ? KEYCODE_DPAD_RIGHT : KEYCODE_DPAD_LEFT);
    OH_Input_SetKeyEventAction(event, KEY_ACTION_DOWN);
    int32_t down = OH_Input_InjectKeyEvent(event);
    OH_Input_SetKeyEventAction(event, KEY_ACTION_UP);
    int32_t up = OH_Input_InjectKeyEvent(event);
    OH_Input_DestroyKeyEvent(&event);
    return down || up ? 1 : 0;
}

// External input never uses a model-supplied window id. Check the selected visible main
// window again after the system prompt, immediately before sending a click or wheel event.
bool VisibleMain(int32_t id, const char *label, bool untitled = false, bool byId = false)
{
    WindowManager_MainWindowInfo *items = nullptr;
    size_t count = 0;
    if (OH_WindowManager_GetAllMainWindowInfo(&items, &count) != 0 || !items) return false;
    size_t matches = 0;
    bool selected = false;
    for (size_t i = 0; i < count; ++i) {
        const auto &item = items[i];
        if (!item.showing || item.displayId != original.displayId) continue;
        if (byId) {
            if (item.windowId != id) continue;
            ++matches;
            selected = untitled ? (!item.label || !*item.label) :
                (item.label && strcmp(item.label, label) == 0);
            continue;
        }
        if (untitled) {
            if (item.label && strcmp(item.label, label) == 0) { selected = false; break; }
            if (item.windowId == original.id || (item.label && *item.label)) continue;
        } else if (!item.label || strcmp(item.label, label) != 0) continue;
        ++matches;
        selected = item.windowId == id;
    }
    OH_WindowManager_ReleaseAllMainWindowInfo(items);
    return selected && matches == 1;
}

bool ClearTop(const WindowManager_Rect &rect, int32_t height, int32_t fieldX = -1, int32_t fieldY = -1)
{
    WindowManager_Rect *list = nullptr;
    size_t count = 0;
    if (OH_WindowManager_GetAllWindowLayoutInfoList(original.displayId, &list, &count) != 0 || !list) return false;
    bool covered = false;
    for (size_t i = 0; i < count; ++i) {
        const auto &w = list[i];
        if (Same(w, rect)) break;
        // A reviewed editor is bound to its exact point, not the whole window.
        if (fieldX >= 0 && fieldY >= 0) {
            if (Contains(w, fieldX, fieldY)) covered = true;
            continue;
        }
        if (w.posX < int64_t(rect.posX) + rect.width && int64_t(w.posX) + w.width > rect.posX &&
            w.posY < int64_t(rect.posY) + height && int64_t(w.posY) + w.height > rect.posY) covered = true;
    }
    bool found = false;
    int total = 0;
    for (size_t i = 0; i < count; ++i) {
        if (Same(list[i], rect)) found = true;
        if (list[i].width == rect.width && list[i].height == rect.height) ++total;
    }
    OH_WindowManager_ReleaseAllWindowLayoutInfoList(list);
    return found && total == 1 && !covered;
}

napi_value ClickVisible(napi_env env, napi_callback_info info)
{
    int32_t a[9];
    if (!Args(env, info, a, 9)) return Number(env, -1);
    Guard guard;
    if (!owner || ownerEnv != env || owner != a[0] || consumed) return Number(env, -1);
    consumed = true;
    const int32_t target = a[1], kind = a[2], x = a[7], y = a[8];
    if (target <= 0 || target == original.id || kind < 0 || kind > 2 ||
        a[3] < 0 || a[4] < 0 || a[5] < 1000 || a[6] < 400) return Number(env, -2);
    WindowManager_Rect rect{};
    rect.posX = a[3]; rect.posY = a[4]; rect.width = a[5]; rect.height = a[6];
    if (x < 0 || y < 0) return Number(env, -2);
    const int dx = x - rect.posX, dy = y - rect.posY;
    if (!Contains(rect, x, y) || Contains(original.windowRect, x, y) ||
        (kind == 0 ? (dy < 22 || dy > 56 || dx < 360 || dx > a[5] - 315) :
        (dy < 44 || dy > 92 || dx < a[5] / 4 || dx > a[5] - a[5] / 3))) return Number(env, -2);
    WindowManager_WindowProperties now{};
    if (!ReadWindow(original.id, now) || now.displayId != original.displayId ||
        !Same(original.windowRect, now.windowRect) || !Same(original.drawableRect, now.drawableRect) ||
        !ModifiersReleased() || !VisibleMain(target, kind == 0 ? "新标签页-浏览器" : "日历") || !ClearTop(rect, kind == 0 ? 76 : 132) ||
        Status() != AUTHORIZED) return Number(env, -3);
    return Number(env, Click(x, y, target));
}

// Match the full stack sampled after approval, including equally sized neighbours.
// The identity and coordinates come from the live, locally verified window, never from the model.
bool SameStack(const double *stack, uint32_t length, const WindowManager_Rect &rect,
    bool pointOnly, int32_t x, int32_t y)
{
    WindowManager_Rect *list = nullptr;
    size_t count = 0;
    if (OH_WindowManager_GetAllWindowLayoutInfoList(original.displayId, &list, &count) != 0 || !list) return false;
    bool valid = count == length / 4;
    bool found = false;
    for (size_t i = 0; i < count && valid; ++i) {
        const auto &w = list[i];
        const int64_t values[] = {w.posX, w.posY, w.width, w.height};
        for (uint32_t j = 0; j < 4; ++j) {
            if (stack[i * 4 + j] != values[j]) { valid = false; break; }
        }
        if (Same(w, rect)) {
            if (found) valid = false;
            found = true;
        } else if (!found && w.posX < int64_t(rect.posX) + rect.width &&
            int64_t(w.posX) + w.width > rect.posX && w.posY < int64_t(rect.posY) + rect.height &&
            int64_t(w.posY) + w.height > rect.posY) {
            // Resolve the press against the topmost window at the exact point.
            if (!pointOnly || Contains(w, x, y)) valid = false;
        }
    }
    OH_WindowManager_ReleaseAllWindowLayoutInfoList(list);
    return valid && found;
}

// Only literal ASCII keys are decoded here. No caller-supplied key codes or chords.
int FieldKey(char c)
{
    if (c >= '0' && c <= '9') return KEYCODE_0 + c - '0';
    if (c >= 'a' && c <= 'z') return KEYCODE_A + c - 'a';
    if (c == ' ') return KEYCODE_SPACE;
    if (c == '-') return KEYCODE_MINUS;
    if (c == '.') return KEYCODE_PERIOD;
    return -1;
}

int TypeChar(int target, int key)
{
    auto *event = OH_Input_CreateKeyEvent();
    if (!event) return -1;
    OH_Input_SetKeyEventWindowId(event, target);
    OH_Input_SetKeyEventDisplayId(event, original.displayId);
    OH_Input_SetKeyEventKeyCode(event, key);
    OH_Input_SetKeyEventAction(event, KEY_ACTION_DOWN);
    int down = OH_Input_InjectKeyEvent(event);
    OH_Input_SetKeyEventAction(event, KEY_ACTION_UP);
    int up = OH_Input_InjectKeyEvent(event);
    OH_Input_DestroyKeyEvent(&event);
    return down || up ? 1 : 0;
}

// Check again after the focus click. Never paste an earlier value or a newly copied value.
int PasteField(int target, uint32_t revision)
{
    OH_Pasteboard *board = OH_Pasteboard_Create();
    if (!board) return 2;
    if (!revision || OH_Pasteboard_GetChangeCount(board) != revision) {
        OH_Pasteboard_Destroy(board);
        return 2;
    }
    auto *ctrl = OH_Input_CreateKeyEvent();
    if (!ctrl) {
        OH_Pasteboard_Destroy(board);
        return 2;
    }
    OH_Input_SetKeyEventWindowId(ctrl, target);
    OH_Input_SetKeyEventDisplayId(ctrl, original.displayId);
    OH_Input_SetKeyEventKeyCode(ctrl, KEYCODE_CTRL_LEFT);
    OH_Input_SetKeyEventAction(ctrl, KEY_ACTION_DOWN);
    const auto down = OH_Input_InjectKeyEvent(ctrl);
    const timespec settle = {0, 45000000};
    nanosleep(&settle, nullptr);
    const bool ready = !down && Status() == AUTHORIZED && MonotonicMillis() < pending.until &&
        OH_Pasteboard_GetChangeCount(board) == revision && VisibleMain(target, pending.label) &&
        ClearTop(pending.rect, pending.rect.height, pending.fieldX, pending.fieldY);
    const auto paste = ready ? TypeChar(target, KEYCODE_V) : 1;
    nanosleep(&settle, nullptr);
    OH_Input_SetKeyEventAction(ctrl, KEY_ACTION_UP);
    const auto up = OH_Input_InjectKeyEvent(ctrl);
    OH_Input_DestroyKeyEvent(&ctrl);
    OH_Pasteboard_Destroy(board);
    return paste || up ? 3 : 0;
}

napi_value ActVisible(napi_env env, napi_callback_info info)
{
    napi_value args[13];
    size_t n = 13;
    bool untitled = false;
    int32_t a[9];
    if (napi_get_cb_info(env, info, &n, args, nullptr, nullptr) != napi_ok || (n != 12 && n != 13) ||
        napi_get_value_bool(env, args[11], &untitled) != napi_ok) return Number(env, -1);
    // 8 = reviewed paste, 9 = reviewed search, 10 = drag from the verified point.
    int32_t op = -1;
    if (napi_get_value_int32(env, args[2], &op) != napi_ok) return Number(env, -1);
    const bool paste = op == 8, enter = op == 9, moving = op == 10;
    int32_t end[2]{};
    if (moving) {
        uint32_t length = 0;
        if (n != 13 || napi_get_array_length(env, args[12], &length) != napi_ok || length != 2) return Number(env, -1);
        for (uint32_t i = 0; i < 2; ++i) {
            napi_value item;
            double v;
            if (napi_get_element(env, args[12], i, &item) != napi_ok ||
                napi_get_value_double(env, item, &v) != napi_ok ||
                napi_get_value_int32(env, item, &end[i]) != napi_ok || v != end[i]) return Number(env, -1);
        }
    }
    uint32_t revision = 0;
    if (paste && (n != 13 || napi_get_value_uint32(env, args[12], &revision) != napi_ok || !revision))
        return Number(env, -1);
    if (enter && n != 12) return Number(env, -1);
    const bool fill = n == 13 && !paste && !moving;
    char text[41] = {};
    size_t bytes = 0, written = 0;
    if (fill) {
        if (napi_get_value_string_utf8(env, args[12], nullptr, 0, &bytes) != napi_ok || !bytes || bytes >= sizeof(text) ||
            napi_get_value_string_utf8(env, args[12], text, sizeof(text), &written) != napi_ok || written != bytes ||
            strlen(text) != bytes) return Number(env, -1);
        for (size_t i = 0; i < bytes; ++i) if (FieldKey(text[i]) < 0) return Number(env, -1);
    }
    for (size_t i = 0; i < 9; ++i) {
        double v;
        if (napi_get_value_double(env, args[i], &v) != napi_ok ||
            napi_get_value_int32(env, args[i], &a[i]) != napi_ok || v != a[i]) return Number(env, -1);
    }
    size_t size = 0;
    char label[241];
    if (napi_get_value_string_utf8(env, args[9], nullptr, 0, &size) != napi_ok || !size || size >= sizeof(label) ||
        napi_get_value_string_utf8(env, args[9], label, sizeof(label), &n) != napi_ok ||
        n != size || strlen(label) != size) return Number(env, -1);
    // Array property reads may invoke JS. Complete them before acquiring the input mutex.
    uint32_t length = 0;
    double stack[1024];
    if (napi_get_array_length(env, args[10], &length) != napi_ok || !length || length > 1024 || length % 4)
        return Number(env, -1);
    for (uint32_t i = 0; i < length; ++i) {
        napi_value item;
        if (napi_get_element(env, args[10], i, &item) != napi_ok ||
            napi_get_value_double(env, item, &stack[i]) != napi_ok) return Number(env, -1);
    }
    Guard guard;
    if (!owner || ownerEnv != env || owner != a[0] || pending.target || drag.target) return Number(env, -1);
    const int32_t target = a[1], kind = a[2], x = a[7], y = a[8];
    const bool field = fill || paste || enter;
    if (field && (!formInput || !selection || !navigationTarget || (fill && kind != 3) || untitled))
        return Number(env, -1);
    if (navigationTarget) {
        const auto now = MonotonicMillis();
        if (!remaining || (target != navigationTarget && target != secondTarget) || expires < 120000 || now < 0 || now >= expires)
            return Number(env, -1);
        --remaining;
    } else {
        if (consumed) return Number(env, -1);
        consumed = true;
    }
    if (target <= 0 || target == original.id || kind < 3 || kind > 10 || ((kind == 6 || kind == 7) && a[6] < 1200) ||
        x < 0 || y < 0 || a[5] <= 0 || a[6] <= 0 ||
        (!formInput && (moving || a[3] < 0 || a[4] < 0 || a[5] < 480 || a[6] < 400))) return Number(env, -2);
    if (formInput) {
        int32_t width = 0, height = 0;
        if (!selection || !navigationTarget || OH_NativeDisplayManager_GetDefaultDisplayWidth(&width) != 0 ||
            OH_NativeDisplayManager_GetDefaultDisplayHeight(&height) != 0 || x >= width || y >= height ||
            (moving && (end[0] < 0 || end[1] < 0 || end[0] >= width || end[1] >= height ||
                (end[0] == x && end[1] == y)))) return Number(env, -2);
    }
    WindowManager_Rect rect{};
    rect.posX = a[3]; rect.posY = a[4]; rect.width = a[5]; rect.height = a[6];
    if (navigationTarget && !formInput) {
        auto &bound = navigationRects[target == navigationTarget ? 0 : 1];
        if (bound.width == 0) bound = rect;
        else if (!Same(bound, rect)) return Number(env, -2);
    }
    if (!Contains(rect, x, y)) return Number(env, -2);
    // The legacy guided-navigation contract is content-only. Desktop gestures
    // use the fresh stack, including after a move, resize or maximize.
    if (!formInput && (Contains(original.windowRect, x, y) || x - a[3] < 16 || x - a[3] >= a[5] - 16 ||
        y - a[4] < 96 || y - a[4] >= a[6] - 16 ||
        (kind != 3 && (x - a[3] != a[5] / 2 || y - a[4] != a[6] / 2)))) return Number(env, -2);
    WindowManager_WindowProperties now{};
    if (!ReadWindow(original.id, now) || now.displayId != original.displayId ||
        !Same(original.windowRect, now.windowRect) || !Same(original.drawableRect, now.drawableRect) ||
        !ModifiersReleased() || !VisibleMain(target, label, untitled, selection) || !SameStack(stack, length, rect, formInput, x, y) ||
        Status() != AUTHORIZED) return Number(env, -3);
    if (moving) {
        drag = {target, x, y, end[0], end[1], 0, MonotonicMillis() + 3000};
        if (DragEvent(TOUCH_ACTION_DOWN)) {
            EndDrag();
            return Number(env, 1);
        }
        // Start moving before focus switches away and the host's timers can
        // be delayed. A stationary press could otherwise open a context menu.
        ++drag.step;
        if (DragEvent(TOUCH_ACTION_MOVE)) {
            EndDrag();
            return Number(env, 1);
        }
        return Number(env, 5);
    }
    if (!field) return Number(env, kind == 3 ? Click(x, y, target) : Wheel(x, y, target, kind == 4 || kind == 6, kind > 5));
    // Re-establish the reviewed field. Never send a key into an unverified window.
    if (Click(x, y, target) != 0) return Number(env, 1);
    pending = {};
    pending.target = target;
    pending.rect = rect;
    pending.fieldX = x;
    pending.fieldY = y;
    memcpy(pending.label, label, size + 1);
    pending.until = MonotonicMillis() + 12000;
    pending.revision = revision;
    pending.length = fill ? bytes : 1;
    if (enter) pending.keys[0] = KEYCODE_ENTER;
    for (size_t i = 0; i < bytes; ++i) pending.keys[i] = FieldKey(text[i]);
    return Number(env, 4);
}

napi_value NextField(napi_env env, napi_callback_info info)
{
    int32_t id;
    if (!Args(env, info, &id, 1)) return Number(env, -1);
    Guard guard;
    if (!owner || ownerEnv != env || id != owner || !pending.target || !formInput) return Number(env, -1);
    const auto time = MonotonicMillis();
    if (time < 0 || time >= expires || time >= pending.until || !ModifiersReleased() ||
        Status() != AUTHORIZED || !VisibleMain(pending.target, pending.label) ||
        !ClearTop(pending.rect, pending.rect.height, pending.fieldX, pending.fieldY)) {
        pending = {};
        return Number(env, 2);
    }
    const int status = pending.revision ? PasteField(pending.target, pending.revision) :
        (TypeChar(pending.target, pending.keys[pending.index]) ? 3 : 0);
    if (!status && ++pending.index < pending.length) return Number(env, 4);
    pending = {};
    return Number(env, status);
}

napi_value Dispatch(napi_env env, napi_callback_info info)
{
    int32_t a[5];
    if (!Args(env, info, a, 5)) return Number(env, -1);
    Guard guard;
    if (!owner || ownerEnv != env || owner != a[0] || consumed) return Number(env, -1);
    consumed = true;
    int32_t kind = a[2], x = a[3], y = a[4];
    if (kind < 0 || kind > 2 || x < 0 || y < 0 || !Contains(original.windowRect, x, y)) return Number(env, -2);
    WindowManager_WindowProperties now{};
    if (!ReadWindow(a[1], now) || now.id != original.id || now.displayId != original.displayId ||
        !Same(original.windowRect, now.windowRect) || !Same(original.drawableRect, now.drawableRect)) return Number(env, -3);
    if (!Exposed(x, y)) return Number(env, -4);
    if (!ModifiersReleased()) return Number(env, -5);
    if (Status() != AUTHORIZED) return Number(env, -6);
    return Number(env, kind == 0 ? Click(x, y, original.id) : Arrow(kind == 2));
}
}

void RegisterInput(napi_env env, napi_value exports)
{
    if (napi_add_env_cleanup_hook(env, CloseAuthorization, env) != napi_ok) return;
    napi_property_descriptor methods[] = {
        {"request", nullptr, Request, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"requestDesktop", nullptr, RequestDesktop, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"requestDesktopCenter", nullptr, RequestDesktopCenter, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"requestCenter", nullptr, RequestCenter, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"chooseCenter", nullptr, ChooseCenter, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"bindLaunched", nullptr, BindLaunched, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"openCenter", nullptr, OpenCenter, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"requestSelection", nullptr, RequestSelection, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"requestNavigation", nullptr, RequestNavigation, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"status", nullptr, Query, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"revoke", nullptr, Revoke, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"clickVisible", nullptr, ClickVisible, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"nextField", nullptr, NextField, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"nextDrag", nullptr, NextDrag, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"actVisible", nullptr, ActVisible, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"dispatch", nullptr, Dispatch, nullptr, nullptr, nullptr, napi_default, nullptr}
    };
    napi_define_properties(env, exports, sizeof(methods) / sizeof(methods[0]), methods);
}
