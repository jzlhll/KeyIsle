#include "Input.h"
#include <algorithm>
#include <array>
#include <map>
#include <vector>

namespace {
// 主线程串行调用。按键按首次按下的顺序记录，共用键在最后一个按钮松开时释放。
constexpr std::array<uint16_t, 4> modifierKeys{56, 59, 58, 55};
using Chord = std::vector<uint16_t>;
std::map<int, Chord> slots;
Chord held;
KeySink sendKey = nullptr;

bool contains(const Chord &keys, uint16_t key) {
    return std::find(keys.begin(), keys.end(), key) != keys.end();
}

void change(uint16_t key, bool down) {
    if (down) held.push_back(key);
    else held.erase(std::find(held.begin(), held.end(), key));
    uint32_t mask = 0;
    for (unsigned i = 0; i < modifierKeys.size(); ++i)
        if (contains(held, modifierKeys[i])) mask |= 1u << i;
    if (sendKey) sendKey(key, down, mask);
}

void releaseUnused() {
    const auto previous = held;
    for (auto it = previous.rbegin(); it != previous.rend(); ++it) {
        const bool active = std::any_of(slots.begin(), slots.end(),
            [&](const auto &slot) { return contains(slot.second, *it); });
        if (!active) change(*it, false);
    }
}
}

void setKeySink(KeySink sink) { sendKey = sink; }

void pressButton(int slot, const uint16_t *keys, int count) {
    if (!keys || count <= 0) return;
    auto &chord = slots[slot];
    chord.assign(keys, keys + count);
    releaseUnused();
    for (auto key : modifierKeys)
        if (contains(chord, key) && !contains(held, key)) change(key, true);
    for (auto key : chord)
        if (!contains(held, key)) change(key, true);
}

void releaseSlot(int slot) {
    slots.erase(slot);
    releaseUnused();
}

void releaseAllKeys() {
    slots.clear();
    releaseUnused();
}
