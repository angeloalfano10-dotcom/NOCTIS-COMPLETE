import type { Register, ThemeFill, ThemeMessageRule, ThemeSetArgs, ThemeSound } from 'claude-code'

import { makeColors } from './make-colors.js'
import { STILL } from './still'

const { theme, problems } = makeColors({
  label: 'offhours NOCTIS',
  only: 'dark',
  roles: { accent: '#ffb36b', danger: '#ff7a6e', success: '#8fd3a6', warning: '#f2c14e', pro: '#8ea2ff' },
  dark: {
    gray: {
      anchors: {
        'surface-0': '#0b0a0c',
        'surface-1': '#121015',
        'surface-2': '#17141a',
        'surface-3': '#1d1920',
        'text-primary': '#f5f2ec',
        'text-secondary': '#cfc8c0',
        'text-muted': '#a39b93',
      },
    },
    git: { added: '#8fd3a6', removed: '#ff7a6e', modified: '#ffb36b', merged: '#8ea2ff' },
  },
})

// Your bubble: warm, amber hairline, a small crescent in the top right corner.
const mine: ThemeMessageRule = {
  color: '#fbf6ee',
  backgroundColor: '#2a1f1c',
  padding: 14,
  paddingLeft: 18,
  paddingRight: 30,
  shadow: { y: 4, blur: 18, color: '#ffb36b26' },
  fill: {
    vector: {
      viewBox: 96,
      slice: 24,
      paths: [
        { d: 'M22 0H74C86 0 96 10 96 22V88C96 92.4 92.4 96 88 96H22C10 96 0 86 0 74V22C0 10 10 0 22 0Z', color: '#ffb36b80' },
        { d: 'M22 1.2H74C85.4 1.2 94.8 10.6 94.8 22V88C94.8 91.8 91.8 94.8 88 94.8H22C10.6 94.8 1.2 85.4 1.2 74V22C1.2 10.6 10.6 1.2 22 1.2Z', color: '#2a1f1c' },
        { d: 'M80 9C76.5 9.6 74 12.6 74 16C74 19.9 77.1 23 81 23C83.8 23 86.2 21.4 87.3 19C85.6 19.8 83.3 19.6 81.6 18.4C78.8 16.4 78.2 12.2 80 9Z', color: '#ffb36b' },
      ],
    },
  },
}

// The reply: a sheet of night glass, lit blue at one corner and amber at the other,
// with the two NOCTIS eyes looking out from the bottom right.
const sheet: ThemeFill = {
  vector: {
    viewBox: 96,
    slice: 24,
    paths: [
      { d: 'M20 0H76C87 0 96 9 96 20V76C96 87 87 96 76 96H20C9 96 0 87 0 76V20C0 9 9 0 20 0Z', color: '#2b2630' },
      { d: 'M20 1H76C86.5 1 95 9.5 95 20V76C95 86.5 86.5 95 76 95H20C9.5 95 1 86.5 1 76V20C1 9.5 9.5 1 20 1Z', color: '#121015' },
      { d: 'M0 24V20C0 9 9 0 20 0H24V1.4H20C9.7 1.4 1.4 9.7 1.4 20V24Z', color: '#6f8cff' },
      { d: 'M96 72V76C96 87 87 96 76 96H72V94.6H76C86.3 94.6 94.6 86.3 94.6 76V72Z', color: '#ffb36b' },
      { d: 'M78 84a2 2.5 0 1 0 4 0a2 2.5 0 1 0 -4 0ZM84.6 84a2 2.5 0 1 0 4 0a2 2.5 0 1 0 -4 0Z', color: '#f5f2eccc' },
    ],
  },
}

const reply: ThemeMessageRule = {
  color: '#f5f2ec',
  backgroundColor: '#121015',
  fill: sheet,
  paddingX: 20,
  paddingTop: 16,
  paddingBottom: 20,
  shadow: { y: 8, blur: 26, color: '#000000a0' },
}

// A quiet room at night: low air, one soft chord, a far-off bell now and then.
const sound: ThemeSound = {
  ambience: {
    layers: [
      { wave: 'brown', drone: true, gain: 0.16, filter: { type: 'lowpass', hz: 320, to: 520 } },
      { wave: 'sine', drone: true, gain: 0.07, notes: ['A2', 'E3'], tremolo: { hz: 0.07, depth: 0.5 } },
      { wave: 'bell', scatter: 0.05, gain: 0.08, notes: ['E5', 'A5', 'B5', 'C#6'], release: 2.5, pan: 0.4 },
    ],
  },
  cues: {
    send: { layers: [{ wave: 'sine', notes: ['E5', 'A5'], step: 0.06, gain: 0.18, release: 0.25 }] },
    tool: { layers: [{ wave: 'triangle', notes: ['E6'], gain: 0.05, release: 0.08 }] },
    done: { layers: [{ wave: 'bell', notes: ['A4', 'C#5', 'E5', 'A5'], step: 0.12, gain: 0.22, release: 1.4 }] },
    ask: { layers: [{ wave: 'bell', notes: ['B4', 'E5'], step: 0.18, gain: 0.25, release: 1 }] },
    error: { layers: [{ wave: 'triangle', notes: ['E4', 'C4'], step: 0.14, gain: 0.2, release: 0.5 }] },
    compact: { layers: [{ wave: 'sine', notes: ['A5', 'E5', 'A4'], step: 0.09, gain: 0.12, release: 0.6 }] },
    click: { layers: [{ wave: 'bell', notes: ['A4', 'B4', 'C#5', 'E5', 'F#5', 'A5'], gain: 0.16, release: 1.2 }] },
  },
}

const base: ThemeSetArgs = {
  colors: theme,
  overrideColorScheme: 'dark',
  backdrop: { scene: 'night', glass: { blur: 14, tint: '#0d0b0f', opacity: 0.66 } },
}

const look: ThemeSetArgs = {
  ...base,
  sound,
  style: {
    Text: { fontFamily: ['sans'], fontSize: 15, lineHeight: 24 },
    Heading: { color: '#ffd2a2', fontWeight: 'bold', letterSpacing: -0.4 },
    UserMessage: mine,
    AssistantMessage: reply,
    ToolUse: {
      color: '#cfc8c0',
      backgroundColor: '#100e12f2',
      borderColor: '#f5ebe11f',
      radius: 13,
      paddingX: 12,
      paddingY: 3,
    },
  },
}

export const register: Register = on => {
  on('session.start', async ($, e, next) => {
    const unpainted = problems.find(line => line.startsWith("Desktop won't paint"))
    if (unpainted !== undefined) {
      $.ui.toast(unpainted)
    }

    try {
      const set = await $.theme.set(look)
      if (!set.isDrawn) {
        $.ui.log(set.reason)
      }
    } catch (error) {
      $.ui.log(String(error))
      await $.theme.set(base)
    }

    return next(e)
  })

  on('ui.render', { component: 'Backdrop' }, ($, e, next) => {
    if (e.surface !== 'desktop' && e.surface !== 'mobile') {
      return next(e)
    }
    if (e.props.scene !== 'night') {
      return next(e)
    }
    const { Shader, Svg } = $.ui.resolve(e)

    return (
      <Shader module="./night.ts">
        <Svg source={STILL} alt="A night sky with a crescent moon, soft hills and NOCTIS with its two eyes" isInteractive />
      </Shader>
    )
  })
}
