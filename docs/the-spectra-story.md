# I needed a drone link. I ended up building a modem.

*April to December 2026: from a data link I couldn't buy to a complete OFDM
modem on a small FPGA.*

I wanted a 10 Mbps data link for a drone, over about 1 km. That was the whole
project.

I started with single chips. The nRF24L01 stops at 2 Mbps. LoRa parts have the
range but not the speed. The proper drone radios were closed, expensive, or
both. The open projects mostly run on modified Wi-Fi chips, so the Wi-Fi
firmware decides what you can and can't do.

So I needed a software-defined radio, and the ones I looked at were made for a
bench, not for a drone. In April I started my own: an AD9361 radio and an
Artix-7 FPGA on an M.2 card, the size of an SSD, that plugs straight into a
companion computer.

The first design did what most SDRs do: stream raw radio samples to the
computer. Then I ran into the real problem: **raw samples are not a link.**
Someone still has to find the packet, correct the frequency, estimate the
channel, fix the errors and ask again for whatever got lost. That someone was
going to be me.

## The board: LiteX

Before any modem, the board itself needed a brain. The FPGA has to talk PCIe to
the computer, USB when there is no PCIe, high-speed LVDS to the AD9361, and SPI
to configure it. There's also external memory, several clocks, and a set of
registers so software can control it all.

Each of those can be a project of its own. PCIe is the scary one. The Artix-7
has a PCIe block in the silicon, but around it you still need packet handling,
DMA, interrupts and a Linux driver. I'm one person, and I wanted to build a
radio, not spend a year on a bus.

[LiteX](https://github.com/enjoy-digital/litex) is what made it possible. It's
an open-source framework from Enjoy-Digital for building a complete FPGA system
**in Python**. You don't wire a thousand signals by hand. You describe the
system: this clock, this PCIe core, this DMA, these registers. LiteX connects
the pieces, generates the Verilog, and runs Vivado to build the bitstream.

It comes with a family of cores, and
[LitePCIe](https://github.com/enjoy-digital/litepcie) is the one I owe the most
to. It gave me DMA, interrupts and register access over PCIe, and I can read
every line of it. In my final design the PCIe and DMA side takes about 2,500
LUTs, roughly 8% of the chip. On a 50T, that is the difference between having
room for a modem and not having it.

I also had a very good example to learn from.
[LiteX-M2SDR](https://github.com/enjoy-digital/litex_m2sdr) is Enjoy-Digital's
own M.2 radio with an AD9361, on a much bigger Artix-7 200T. I studied its pin
map while planning mine. At first I carried a trimmed copy of its AD9361 core
in my project. That was a mistake. The version I had copied had a bug that mixed
bits from one transmitted sample into the next. They had already fixed it, and
my copy never got the fix. So I deleted about 400 copied lines and used their
core directly.

What I like most is how small things stay. To add a control register, I write a
few lines with a name and a description, and LiteX gives it an address and puts
it in the register map. PCIe, USB and JTAG can all reach the same registers, so
if one path is dead, I can look in through another. For a board I've never
powered on, that matters.

LiteX didn't force me to write everything its way either. The modem is
hand-written Verilog, thousands of lines of it. To LiteX it's **one block**
with a stream going in, a stream coming out, and some pins to the radio. The
file that joins PCIe, the modem and the AD9361 into one FPGA is about 200 lines
of Python.

It wasn't all smooth. LitePCIe raises its receive interrupt when a DMA buffer
is completely full. That's perfect for streaming samples, but my packets are
short and never fill one, so the interrupt would never have come. I found that
in simulation and added my own, one per packet. Then the finished design missed
a clock limit inside the PCIe block by **0.016 nanoseconds**. After
some digging, the fix was a single option that LitePCIe already had.

That's the part of open source I value. When something doesn't fit, you can
open the code, find out why, and change it. With a closed core I would have
been writing to a support forum.

LiteX also changed how I think about my own work. My next project, an error
correction accelerator called LiteFEC, takes its idea from Enjoy-Digital's
LiteDSP: say what you want in a few lines of Python, and get the hardware. It
already does Viterbi, Reed-Solomon and LDPC in simulation, for a bigger FPGA.

So the plumbing had an answer. The modem didn't.

## Where I started: openwifi

For the modem, I began by spending time with [openwifi](https://github.com/open-sdr/openwifi),
and it looked like a decent place to start. It's a complete, open-source Wi-Fi
design for an FPGA with an AD9361-family radio, and it works with ordinary
phones and laptops. Its receiver is built on OpenOFDM. If anyone had already
solved my problem, it was them.

Then I looked at the list of supported boards, and mine wasn't close to any of
them. **Every one uses a Zynq chip**, an FPGA with ARM processors beside it.
Linux and the openwifi driver run on those processors. The smallest Zynq on the
list, the 7020, has 53,200 LUTs. My Artix-7 50T has 32,600 and no processor at
all.

That scared me. If a project this good didn't run on a chip this small, why
would mine fit?

There was a second catch. openwifi uses Xilinx's Viterbi decoder, and with the
free evaluation licence it **stops after about two hours**, until you reload
the FPGA. That's fine on a bench. It isn't fine on something that flies.

But openwifi also has a harder job than mine. It has to be real Wi-Fi, and
answer other devices within 10 microseconds. A drone link only has to talk to
its other half. I could leave out everything Wi-Fi needs and spend the space on
surviving a bad channel.

So I took the lessons and started on a modem of my own.

## No budget for MATLAB

The usual way to build a modem like this is MATLAB and Simulink. You design the
waveform there, simulate it, and a toolbox generates the HDL. It's a good
workflow, but the licence isn't one product. It's MATLAB, plus Simulink, plus a
toolbox for each step, and commercial licences for all of that cost more than I
could pay.

So I had to build my own tools: the simulator, the channel models with their
noise, echoes and Doppler, the test vectors, and the scripts that compare the
hardware with the model bit by bit. I leaned on open-source projects for some
parts, and the FFT in the FPGA is Xilinx's free core. Almost everything else in
the signal chain, I had to write.

It was slower, and some days it felt like building the workshop before building
the chair. But I know why every block is there, because I had to make each one
work. And anyone can run it without buying a licence.

## First, Python

Before I could write a modem, I had to learn the signal processing.
[PySDR](https://pysdr.org) is where I got the basics. It's a free online
tutorial that teaches SDR through Python, and it's a great place to begin.

Then I found [liquid-dsp](https://github.com/jgaeddert/liquid-dsp), another
great project: a C library with the building blocks of a radio, from filters
and modems to error correction and complete OFDM frames. It became the
inspiration for my own library. I wanted that same feeling of small blocks you
can snap together, but in Python.

I called it **SpectraCUDA**, and the documentation is at
[spectracuda.readthedocs.io](https://spectracuda.readthedocs.io/en/latest/).
Everything is a parameter: FFT size, modulation, pilots, error correction, sync
method. In a few lines you can build a transmitter and receiver and send a
packet between them.

The name comes from the first plan, which was to run it all on an NVIDIA GPU
with CUDA. I wrote a CUDA decoder for LDPC, and it beat the CPU by 2 to 3.7
times. Then I ran the full receiver on the GPU, and it was slower than the CPU.
The data kept travelling back and forth between the two, and that ate the
gain. So I went back to the CPU. The name stayed.

Python was the right place to be wrong. I could change an idea and know quickly
whether it worked.

It was also slow. My target computer was a Raspberry Pi 5, so I went after one
bottleneck at a time. Not everything worked: my first NEON Viterbi decoder was
**2.1 times slower** than plain C. I threw it out and rewrote it wider, and
that one was faster. Then I changed the method completely, and that version was
**5 times faster** again. The same approach went into sync, frequency
correction and Reed-Solomon.

By 9 September, one Pi 5 core was decoding **12 Mbps** of 64-QAM. The original
goal was 10.

## Then, real radio

At the end of August I put it on the air with two Raspberry Pi 5s and two
PlutoSDRs. In the first recorded run, 468 packets were decoded and 98.1% passed
their CRC.

Then I looked at the packets that never got decoded at all.

The room had at least 20 Wi-Fi mesh devices, some of them 10 to 20 cm from my
antennas. My receiver finds a packet by looking for a signal that repeats
itself. Wi-Fi packets also start with a signal that repeats itself. The
receiver was being fooled up to **700 times a second**, and every false alarm
was a chance to miss a real packet.

I changed nothing in the code and moved to a quieter frequency. 64-QAM went
from 66% of packets at 2.483 GHz to 95.6% at 5.86 GHz. That taught me how much
of a radio's performance is simply the room it's in.

Long packets had a different problem. A 1,024-byte packet got through only
**22%** of the time. The two radios' clocks never match exactly, and over a
long packet that small error keeps growing. I wasn't tracking it. Once I used
the pilots to correct every symbol, the same test went to **80%**.

The strangest one was a freeze. Sometimes the receiver stopped for up to **4.5
seconds**. Noise had looked like a valid header, and that fake header asked for
an error correction code I wasn't using. The receiver politely started building
it, while real packets went by. Now it ignores any code it wasn't told to
expect. In the long run after that fix, 177 of 179 decoded packets passed their
CRC.

I could have simulated for months without looking for any of these.

## From packets to a link

A modem that delivers most packets still isn't a link. Something has to decide
what happens to the rest.

So I wrote a link layer on top. It borrows its three modes from LTE: send as it
is, send with numbering, or send with acknowledgement. It cuts big messages
into packets and joins them again. In the acknowledged mode, the receiver
reports what is missing and only those packets are sent again. The two ends
agree on their settings before they start, and they report link quality, so the
transmitter can drop to a safer modulation when things get bad.

This part runs in Python. It isn't connected to the FPGA modem yet.

## Video can break, commands can't

A drone link carries two very different things. **Video** is big and constantly
replaced: lose a packet, and a newer one is already on the way. **MAVLink**, the
language of drone commands and telemetry, is tiny. But "return to home" has to
arrive.

My first packet format put everything under one checksum. One bad piece of
video could take the command down with it. That is exactly the wrong way to
fail.

So I split the packet in two:

| | Commands (MAVLink) | Video and other data |
|---|---|---|
| Size | Up to 320 bytes, usually about 72 | The rest of the packet |
| Modulation | Always QPSK, the safest of the three | QPSK, 16-QAM or 64-QAM, as the link allows |
| Protection | Its own checksum and error correction | Its own checksum and error correction |
| If lost | Plan: send again | Plan: skip it and move on |

The command part is always sent the same way, so the receiver can't be told the
wrong settings for it. It's also cheap: a typical MAVLink message takes 5 of
the 128 symbols in a full packet. In my tests I destroyed every symbol of the
video part, and the command still came through perfectly.

The header got the same care. It says how long the packet is and how to decode
it, so if the header is wrong, everything after it is lost. It now has its own
error correction and its own checksum.

The protected header is in the FPGA. The separate command part works in the
Python modem, and the FPGA leaves room for it in the header, but can't send or
decode it yet. I also haven't put a real camera stream or a real flight
controller through the link. The packet is ready for them. The flight is still
ahead.

## Drones move

One channel estimate at the start of a packet is fine if nothing moves. On a
drone, that estimate is out of date before the packet ends.

This isn't a new problem, so I looked at how the big standards solve it. LTE
phones work in fast cars and trains because the signal carries known reference
symbols, repeated all the time. Wi-Fi was designed for people sitting still,
but Wi-Fi 6 added an option for moving devices: **midambles**, known symbols in
the middle of a packet.

I took the idea from both. From Wi-Fi, a full known symbol repeated inside the
packet, so the receiver can measure the whole channel again. From LTE, how
often to do it. LTE refreshes about every millisecond, and at 10 Msps my
midamble every 32 symbols comes to 0.92 milliseconds. The header tells the
receiver whether to expect one every 16, 32 or 64 symbols, or none. I didn't
copy either format. I copied the reasoning, then tested it on my own signal.

While testing them I learned something
I hadn't expected. **Speed alone isn't the problem.** If everything shifts
together, the receiver just corrects it. What hurts is an echo that shifts by a
different amount from the direct signal.

Strong echoes needed more. Soft decisions tell the decoder how sure each bit
is. A second interleaver spreads the damage, so one faded part of the band
doesn't wipe out a run of neighbouring bits. In the worst simulated tests,
neither was enough alone, and together they brought back most of the packets.

Then I tested it at **300 km/h**, in simulation, at 5.8 GHz and with packets up
to the full 128 symbols. Without an echo, no packets were lost: QPSK at 8 dB
SNR, 16-QAM at 12 dB, 64-QAM at 18 dB. An echo is much harder on 64-QAM. At 40
Msps, with a midamble every 16 symbols, it survived an echo of 15% at 18 dB and
20% at 22 dB. At 25% it failed. That's when a drone should step down to 16-QAM,
which came through the 20% echo test at 22 dB without losing a packet.

I also got things wrong. For a while my simulations said midambles cost me
packets even on a still channel. It was a mistake in my test setup, and I wrote
up the retraction next to the original claim.

## Then, the FPGA

In September I started moving the modem into hardware. I tried high-level
synthesis first and dropped it within days: I could make the blocks much
smaller by writing the Verilog by hand.

OpenOFDM, the receiver inside openwifi, was my textbook. I read how it did
things, borrowed ideas, and measured every block of mine against it. Some
comparisons hurt. My first soft demapper took 2,858 LUTs and 29 DSPs, while
theirs took about 150 LUTs. I went back to Python, found a much simpler method
that worked just as well, and got it down to **728 LUTs and no DSPs**.

I wrote my own Viterbi decoder too, so there is no licence and nothing stops
after two hours. It isn't free: about 3,800 LUTs, against 2,116 LUTs and four
block RAMs for the Xilinx core in my OpenOFDM build. In return it takes soft
decisions and keeps up with 40 Msps. I wrote the Reed-Solomon decoder as well.
It started at 5,387 LUTs and ended near 2,600.

One rule held it all together: **Python leads, hardware follows.** Every block
had to match the Python version, and Python had already worked over the air.
When the two disagreed, I knew where to look. That's how I found that my
frequency correction had never been applied to the right packet, a bug that
small test offsets had been hiding.

My first receiver was one long chain, and every change in one place could break
another. In October I split it into three parts:

| Part | What it does | Works on | LUTs in the receiver |
|---|---|---|---|
| **Time** | Finds the packet, corrects the frequency, runs the FFT | Radio samples | about 7,000 |
| **Frequency** | Estimates the channel, equalizes, tracks the pilots, makes soft bits | OFDM symbols | about 6,000 |
| **Bit** | Removes the interleaving, runs Viterbi and Reed-Solomon, checks the CRC | Bits | about 7,100 |

Each part has its own tests, and the bit part runs on its own faster clock. I
could now work on one without fear of breaking the other two. I didn't plan for
them to come out nearly the same size, but they did.

Then came the fight for space. One early version of the full modem filled 87% of
the LUTs and still failed timing, before PCIe was even in. I parked it and went
through the design block by block. The header decoder lost 640 LUTs. The pilot
tracking lost 600. One change saved more than 1,500 in a single commit, and I
undid it the same day, because it made the receiver worse at hearing weak
signals. A smaller modem that can't hear isn't a saving.

By late December it was all in one small Artix-7 50T:

- a full transmitter and receiver, QPSK to 64-QAM, up to 40 Msps
- pilots, midambles, soft Viterbi, Reed-Solomon and two interleavers
- the AD9361 interface, PCIe, and a Linux driver
- 88% of the LUTs, 86% of the block RAM, 99.9% of the slices, and all timing met

It fitted, on the chip I had been afraid of.

## The same bug, twice

On 26 December I was comparing my sync block with OpenOFDM's and wondered what
a plain steady tone would do to it. A tone repeats itself too.

The hardware receiver lost up to 51 of 60 good packets. Python lost none.

It was the September problem again in a new form. While the hardware was busy
with one false alarm, it held on to the next one and ignored the real packet
arriving behind it. The fix was two lines: if something stronger shows up, take
that instead. After it, 60 out of 60.

All my earlier tests had passed. They used clean signals and noise, and
real air has other things in it.

## What I'd tell someone starting this

- **Get on the air early.** Two cheap radios in a noisy room found problems
  that my simulations hadn't.
- **Keep a version you trust.** Without the Python modem, every hardware bug
  would have been a guess.
- **Measure before you believe.** My faster decoder was slower, and my midamble
  penalty didn't exist.
- **Write down what failed.** Half of this story came from those notes. I also
  turned what I learned into an
  [OFDM Field Guide](https://spectracuda.readthedocs.io/en/latest/), for the
  next person who starts where I did.

I also didn't do it entirely alone. I worked with an AI coding assistant
through much of it, and learned a great deal from people who published their
work: PySDR, openwifi, OpenOFDM, liquid-dsp, LiteX and LitePCIe, libcorrect.

## Where this is going

I set out to build one link. Along the way I ended up with three pieces that are
useful on their own:

- **SpectraCUDA** describes the modem in Python and proves that it works.
- **LiteX** builds the FPGA system around it.
- **LiteFEC** does the heavy error correction, for any radio and not only mine.

Today I'm the link between them. I design in Python, write the Verilog by hand,
and check one against the other. I'd like to make that gap smaller. You would
describe your modem in Python, test it, and get a LiteX design with the right
blocks already chosen and connected: this FFT size, this decoder, these
registers, this DMA.

I don't mean turning Python code into Verilog. I tried generated hardware, and
my hand-written blocks were smaller. I mean using the Python description to
pick and connect hardware blocks that are already written and tested. Python
would stay the reference that every build is checked against, as it is now.

LiteFEC has its own next step. The hardware side works in simulation, but an
application can't use it from a computer yet. It needs a driver and a simple
library: hand over soft bits, name the code, get the data back. Then a
satellite receiver or somebody else's modem could use it without knowing what's
inside.

That workflow doesn't exist yet. But I couldn't find these tools at a price
I could pay, and I'd like the next person to find them.

## What isn't done

The FPGA modem has never decoded a real radio signal. It matches Python in
simulation, it meets timing, and there's a bitstream, but the board is still
clearing customs. Everything I've said about the air was the Python version on
Plutos.

It also can't yet tell my preamble from someone else's. It survives false
alarms better now, but the proper answer is to check for my own sequence, and
that's still on the list.

And the pieces aren't all joined up. The link layer and the protected commands
are in Python, the fast modem is in the FPGA, and the Linux driver between them
has only met a simulated board.

So the next milestone is a small one to describe: one short packet, sent by one
board and decoded by another.

I've been working towards that packet since April.
