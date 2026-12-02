import { useLocalStorage, usePreferredDark } from '@vueuse/core'
import { computed, watchEffect } from 'vue'

/** 设置 → 通用 → 显示: long tool-output lines wrap; off keeps them whole and scrolls sideways. */
export const wrapToolOutput = useLocalStorage('ashira.wrapToolOutput', true)

/** 设置 → 通用 → 显示: tool cards show only their header until opened. The running reply's
 *  newest tool, a failed one and the todo board stay open. */
export const foldToolOutput = useLocalStorage('ashira.foldToolOutput', false)

/** 设置 → 通用 → 终端: the terminal tab wraps at its width; off gives it `NO_WRAP_COLS` columns and a sideways scroll. */
export const wrapTerminal = useLocalStorage('ashira.wrapTerminal', true)
export const NO_WRAP_COLS = 240

/** 设置 → 通用 → 外观: light, dark or follow the OS. Defaults to dark, the page's look before the
 *  setting existed. `index.html` reads the same key before first paint to avoid a flash. */
export const themeMode = useLocalStorage<'light' | 'dark' | 'system'>('ashira.themeMode', 'dark')

const prefersDark = usePreferredDark()
export const isDark = computed(() => themeMode.value === 'system' ? prefersDark.value : themeMode.value !== 'light')

watchEffect(() => {
  const root = document.documentElement
  root.classList.toggle('dark', isDark.value)
  root.style.colorScheme = isDark.value ? 'dark' : 'light'
})
