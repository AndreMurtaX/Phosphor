#!/usr/bin/env python3
"""Writes the sounds the audio tests listen to, beside this file.

tone.wav   0.2 s, 48 kHz, one channel, a square wave of exactly half the full
           height, so what is heard has a height known by arithmetic.
left.wav   the same in the left channel of two, silence in the right.
tone.ogg   0.2 s of a sine at half height, in each format that loses something,
tone.mp3   and tone.flac, which loses nothing. These three need the soundfile
tone.flac  module (pip install soundfile); without it they are left as they are.

one.wav    a single sample.
mute.wav   0.2 s of silence, and
loud.wav   0.2 s of half height without a wave, both at 44.1 kHz, which is not the mixer's own rate.
nobody.wav tone.wav with no channels in its header.
list.wav   tone.wav with a list of its own loops that says it is longer than it is.
hurt.ogg   tone.ogg with one byte of a length changed, short.ogg without its end,
short.ogg  and short.mp3, which has a header and no sound.
short.mp3

tag_hurt.ogg    hurt.ogg and nobody.wav behind an ID3 tag, and tone.ogg behind one, which
tag_nobody.wav  is a sound.
tag_tone.ogg
loops.ogg       tone.ogg with comments that tell it to loop for ever, by 0 samples.
double.wav      a sine of half height in 64-bit samples, as numpy writes them, one channel.
nowhere.wav     tone.wav in the last two channels of four, given to no loudspeaker, and
four.wav        the same with nothing said of loudspeakers.
behind.wav      tone.wav in two channels, given to the loudspeakers behind.
blocks.wav      a square wave in blocks of IMA ADPCM, in the longer header, for no loudspeaker.
zeros.mp3       the first three pieces of tone.mp3 and zeros after them, and
trailer.mp3     all of them, with a line of text after them.
gap.mp3         tone.mp3 twice, some text, and tone.mp3 again, without its first piece, which
                says how many follow.
short_gap.mp3   the first four pieces of tone.mp3, some text, and four more.
other_rate.mp3  ten silent pieces at 44.1 kHz and then tone.mp3, and
other_kind.mp3  ten at its own rate, but of the kind that has a checksum, and then tone.mp3.
two_rates.mp3   tone.mp3, a tag, three silent pieces at 44.1 kHz, and tone.mp3 again.
twice.mp3       tone.mp3 whole, a tag, and tone.mp3 whole again. Its first piece says how
                many follow, and there are twice as many.
cut.mp3         tone.mp3 cut in the middle of its last piece, and tone.mp3 again.
click.mp3       the first three pieces of tone.mp3 and a tag after them.
ape.ogg         tone.ogg behind an APE tag.
inside.wav      tone.mp3 in a WAV.
open.ogg        tone.ogg without the mark of its last page.
noise.bin       no sound, but forty times in it what begins a piece of an MP3 of no stated length.
middle.mp3      tone.mp3 from the middle of its first piece.
after.ogg       tone.ogg with a tag after its end.
"""
import math
import os
import struct
import wave

HERE = os.path.dirname(os.path.abspath(__file__))
RATE = 48000
FRAMES = RATE // 5
square = [16384 if (i // 48) % 2 == 0 else -16384 for i in range(FRAMES)]


def write(name, channels, samples, rate=RATE):
    with wave.open(os.path.join(HERE, name), 'wb') as w:
        w.setnchannels(channels)
        w.setsampwidth(2)
        w.setframerate(rate)
        w.writeframes(struct.pack('<%dh' % len(samples), *samples))


write('tone.wav', 1, square)
write('left.wav', 2, [v for s in square for v in (s, 0)])
write('one.wav', 1, [16384])
write('mute.wav', 1, [0] * 8820, 44100)
write('loud.wav', 1, [16384] * 8820, 44100)
try:
    import soundfile
except ImportError:
    print('no soundfile module: tone.ogg, tone.mp3 and tone.flac not written')
else:
    sine = [0.5 * math.sin(2 * math.pi * 500 * i / RATE) for i in range(FRAMES)]
    for name in ('tone.ogg', 'tone.mp3', 'tone.flac'):
        soundfile.write(os.path.join(HERE, name), sine, RATE)


def damage(source, name, change):
    with open(os.path.join(HERE, source), 'rb') as f:
        data = bytearray(f.read())
    with open(os.path.join(HERE, name), 'wb') as f:
        f.write(change(data))


def byte(at, value):
    def change(data):
        data[at] = value
        return data
    return change


damage('tone.wav', 'nobody.wav', byte(22, 0))
damage('tone.wav', 'list.wav', lambda data: data[:4] + struct.pack('<I', len(data) - 8 + 68) + data[8:12] +
       b'smpl' + struct.pack('<I28xI4x6I', 60, 0x8c000001, 0, 0, 100, 199, 0, 0) + data[12:])
damage('tone.ogg', 'hurt.ogg', byte(107, 0))
damage('tone.ogg', 'short.ogg', lambda data: data[:4000])
damage('tone.mp3', 'short.mp3', lambda data: data[:700])

TAG = b'ID3\x03\0\0\0\0\0\x20' + bytes(32)
damage('hurt.ogg', 'tag_hurt.ogg', lambda data: TAG + data)
damage('nobody.wav', 'tag_nobody.wav', lambda data: TAG + data)
damage('tone.ogg', 'tag_tone.ogg', lambda data: TAG + data)
damage('tone.ogg', 'after.ogg', lambda data: data + b'TAG' + bytes(125))
damage('tone.mp3', 'middle.mp3', lambda data: data[100:])


def ogg_sum(page):
    total = 0
    for byte in page:
        total ^= byte << 24
        for _ in range(8):
            total = ((total << 1) ^ 0x04c11db7 if total & 0x80000000 else total << 1) & 0xffffffff
    return total


def loops(data):
    """The second page begins with the comments; the setup follows them in it."""
    start = data.index(b'OggS', 4)
    count = data[start + 26]
    table = data[start + 27:start + 27 + count]
    body = start + 27 + count
    end = body + sum(table)
    size = 0
    for used, piece in enumerate(table):
        size += piece
        if piece < 255:
            break
    texts = [b'LOOPSTART=100', b'loop_length=0']
    packet = b'\x03vorbis' + struct.pack('<I4sI', 4, b'test', len(texts))
    packet += b''.join(struct.pack('<I', len(t)) + t for t in texts) + b'\x01'
    table = bytes([255] * (len(packet) // 255) + [len(packet) % 255]) + table[used + 1:]
    page = bytearray(data[start:start + 26] + bytes([len(table)]) + table + packet + data[body + size:end])
    page[22:26] = bytes(4)
    page[22:26] = struct.pack('<I', ogg_sum(page))
    return data[:start] + page + data[end:]


damage('tone.ogg', 'loops.ogg', loops)


def wav(name, form, samples):
    data = b'WAVEfmt ' + struct.pack('<I', len(form)) + form + b'data' + struct.pack('<I', len(samples)) + samples
    with open(os.path.join(HERE, name), 'wb') as f:
        f.write(b'RIFF' + struct.pack('<I', len(data)) + data)


wav('double.wav', struct.pack('<HHIIHH', 3, 1, 22050, 22050 * 8, 8, 64), struct.pack('<4410d', *[0.5 * math.sin(2 * math.pi * 500 * i / 22050) for i in range(4410)]))
four = struct.pack('<%dh' % (FRAMES * 4), *[v for s in square for v in (0, 0, s, s)])
wav('nowhere.wav', struct.pack('<HHIIHHHHI', 0xfffe, 4, RATE, RATE * 8, 8, 16, 22, 16, 0) +
    bytes.fromhex('0100000000001000800000aa00389b71'), four)
wav('four.wav', struct.pack('<HHIIHH', 1, 4, RATE, RATE * 8, 8, 16), four)
PCM = bytes.fromhex('0100000000001000800000aa00389b71')
wav('behind.wav', struct.pack('<HHIIHHHHI', 0xfffe, 2, RATE, RATE * 4, 4, 16, 22, 16, 0x30) + PCM,
    struct.pack('<%dh' % (FRAMES * 2), *[v for s in square for v in (s, s)]))
# Each block begins with a sample as it is and the step; the steps after it go up and down.
wav('blocks.wav', struct.pack('<HHIIHHHHI', 0xfffe, 1, RATE, RATE * 256 // 505, 256, 4, 22, 505, 0) +
    b'\x11' + PCM[1:], (struct.pack('<hBB', 16384, 0, 0) + b'\x08\x80' * 126) * 19)
with open(os.path.join(HERE, 'tone.mp3'), 'rb') as f:
    mp3 = f.read()
wav('inside.wav', struct.pack('<HHIIHHH', 0x55, 1, RATE, 16000, 1, 0, 0), mp3 + bytes(len(mp3) % 2))


def pieces(data, count):
    """Of layer 3, MPEG 1, 48 kHz, which is what soundfile writes for tone.mp3."""
    at = 0
    for _ in range(count):
        assert data[at] == 0xff and data[at + 1] & 0xfe == 0xfa and data[at + 2] & 0x0c == 4
        kilobits = (0, 32, 40, 48, 56, 64, 80, 96, 112, 128, 160, 192, 224, 256, 320)[data[at + 2] >> 4]
        at += 144 * kilobits // 48 + (data[at + 2] >> 1 & 1)
    return data[:at]


damage('tone.mp3', 'click.mp3', lambda data: pieces(data, 3) + b'TAG' + bytes(125))
damage('tone.mp3', 'zeros.mp3', lambda data: pieces(data, 3) + bytes(128))
damage('tone.mp3', 'trailer.mp3', lambda data: data + b'nothing that sounds')
damage('tone.mp3', 'gap.mp3', lambda data:
       data[len(pieces(data, 1)):] * 2 + b'nothing that sounds' * 9 + data[len(pieces(data, 1)):])
damage('tone.mp3', 'short_gap.mp3', lambda data: (lambda bare:
       pieces(bare, 4) + b'nothing that sounds' + bare[len(pieces(bare, 4)):len(pieces(bare, 8))])(
       data[len(pieces(data, 1)):]))
damage('tone.mp3', 'twice.mp3', lambda data: data + b'TAG' + bytes(125) + data)
damage('tone.mp3', 'cut.mp3', lambda data: data[len(pieces(data, 1)):-60] + data[len(pieces(data, 1)):])
SILENT_44 = b'\xff\xfb\x90\xc4' + bytes(413)
SILENT_SUM = b'\xff\xfa\x94\xc4' + bytes(380)
damage('tone.mp3', 'other_rate.mp3', lambda data: SILENT_44 * 10 + data[len(pieces(data, 1)):])
damage('tone.mp3', 'other_kind.mp3', lambda data: SILENT_SUM * 10 + data[len(pieces(data, 1)):])
damage('tone.mp3', 'two_rates.mp3', lambda data: data[len(pieces(data, 1)):] + b'ID3' + bytes(40) +
       SILENT_44 * 3 + data[len(pieces(data, 1)):])
damage('tone.ogg', 'ape.ogg', lambda data: b'APETAGEX' + struct.pack('<IIII8x', 2000, 0, 0, 1 << 31) + data)
damage('tone.mp3', 'noise.bin', lambda data: b'MZ' + bytes(98) + b''.join(
    b'\xff\xfb\x04\xc0' + bytes((i * j * 7 + i) % 251 for i in range(200)) for j in range(40)))


def opened(data):
    start = data.rindex(b'OggS')
    page = data[start:]
    page[5] &= 0xfb
    page[22:26] = bytes(4)
    page[22:26] = struct.pack('<I', ogg_sum(page))
    return data[:start] + page


damage('tone.ogg', 'open.ogg', opened)
