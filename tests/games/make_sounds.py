#!/usr/bin/env python3
"""Writes the sounds the audio tests listen to, beside this file.

tone.wav   0.2 s, 48 kHz, one channel, a square wave of exactly half the full
           height, so what is heard has a height known by arithmetic.
left.wav   the same in the left channel of two, silence in the right.
tone.ogg   0.2 s of a sine at half height, in each format that loses something,
tone.mp3   and tone.flac, which loses nothing. These three need the soundfile
tone.flac  module (pip install soundfile); without it they are left as they are.
"""
import math
import os
import struct
import wave

HERE = os.path.dirname(os.path.abspath(__file__))
RATE = 48000
FRAMES = RATE // 5
square = [16384 if (i // 48) % 2 == 0 else -16384 for i in range(FRAMES)]


def write(name, channels, samples):
    with wave.open(os.path.join(HERE, name), 'wb') as w:
        w.setnchannels(channels)
        w.setsampwidth(2)
        w.setframerate(RATE)
        w.writeframes(struct.pack('<%dh' % len(samples), *samples))


write('tone.wav', 1, square)
write('left.wav', 2, [v for s in square for v in (s, 0)])
try:
    import soundfile
except ImportError:
    print('no soundfile module: tone.ogg, tone.mp3 and tone.flac not written')
else:
    sine = [0.5 * math.sin(2 * math.pi * 500 * i / RATE) for i in range(FRAMES)]
    for name in ('tone.ogg', 'tone.mp3', 'tone.flac'):
        soundfile.write(os.path.join(HERE, name), sine, RATE)
