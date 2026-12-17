#pragma once
#include <stdbool.h>
#include <stdint.h>
#ifdef __cplusplus
extern "C" {
#endif

// 每个控件独立持有按键，共用修饰键时只在最后一个控件松开后释放。
typedef void (*KeySink)(uint16_t key, bool down, uint32_t modifiers);
void setKeySink(KeySink sink);
void pressButton(int slot, const uint16_t *keys, int count);
void releaseSlot(int slot);
void releaseAllKeys(void);

#ifdef __cplusplus
}
#endif
