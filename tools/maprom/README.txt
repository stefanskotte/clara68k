MapROM for the Carol68k core on the Base64: the first test on a board
=====================================================================
27 December 2026.  This folder is complete: nothing else is needed from us.

What this is
------------
MapROM lets the Amiga run a Kickstart from a file instead of the ROM in its
socket.  The board keeps the file's contents in its own memory; they stay
there through every reset and are gone when the Amiga is switched off.
MapROM is part of every Carol68k bitstream.  It is off until the program
`maprom` switches it on.  It has been tested in simulation only: this is
its first run on a real board.

In this folder
--------------
  maprom.adf      a floppy image (880 KB, bootable, readable by Kickstart
                  1.3 and newer) with the program `maprom`, its text
                  `maprom.txt`, and a start-up script that shows the state
  maprom          the program by itself (for a hard disk or an SD card)
  maprom.txt      the program's text: commands, which files are taken, rules
  README.txt      this text
  SHA256SUMS.txt  the SHA-256 of each file above

Everything in it is ours, except the boot block of the floppy image, which
is the standard one that amitools' xdftool writes.  There is NO Kickstart
file in this folder and none on the disk: you use your own (below).

What you need
-------------
- An Amiga 500 or 500+ with the Base64 and a Carol68k bitstream (68030 or
  68020; the test was prepared for the 68030 build with FPU and IDE).
- A plain Kickstart ROM in the Amiga's socket.  NOT a WiFi ROM or any other
  ROM that does more than a ROM: MapROM must not be used with one.
- A Kickstart ROM file of your own, different from the ROM in the socket,
  so that you can see the change.  It must be a plain file of 524,288 bytes
  (Kickstart 2.0 and newer) or 262,144 bytes (1.2, 1.3), for an A500, A600
  or A2000.  For example: with Kickstart 3.1 in the socket, a 3.2 file for
  the A500, or a 1.3 file.
- A way to get a floppy image to the Amiga (a floppy emulator, or a real
  disk written from the image).

Putting your Kickstart file where the Amiga can read it
-------------------------------------------------------
Either (a) on the floppy image, with amitools (https://github.com/cnvogelg/amitools,
"pip install amitools", the same on Mac and Windows):

  Mac (Terminal):        xdftool maprom.adf write /path/to/your.rom kick.rom
  Windows (PowerShell):  xdftool maprom.adf write C:\path\to\your.rom kick.rom

The disk has room for one file of 512 KB.  The file is then DF0:kick.rom.
Any other ADF editor does the same.

Or (b) copy it to the hard disk on the SD card (or any disk the Amiga
reads), for example as DH0:kick.rom, and use that name below.

Checking the files (optional)
-----------------------------
  Mac:      shasum -a 256 maprom.adf maprom maprom.txt README.txt
  Windows:  certutil -hashfile maprom.adf SHA256      (and so on, per file)
and compare with SHA256SUMS.txt.  (After you add your Kickstart file to
maprom.adf its sum is of course another.)

The test, step by step
----------------------
Write down what you see at each step, also where it is what is expected.

1. COLD START.  Amiga off for ten seconds.  Put the floppy (image) in DF0.
   Switch on.  The Amiga boots from the floppy and a Shell window shows:

     Carol68k control board at $00E90000, version 1.0.
     MapROM is off:
     the Kickstart is read from the ROM in the socket.
     The Kickstart that runs: version 40.63, exec 40.10.

   (The versions are those of your ROM.  The address can be another one.)
   If it says "No Carol68k control board": stop, and report that.

2. CHECK.  Type:      maprom CHECK DF0:kick.rom
   Expected: the file's size, version and start address, and the line
   "Checksum and length are right."  If the file is refused, the text says why; report it.

3. LOAD.  Type:       maprom LOAD DF0:kick.rom
   Expected: "Loading it into the MapROM image. ..." and, about two seconds
   after the floppy light goes out, the screen goes dark and the Amiga
   starts again BY ITSELF, as after Ctrl-Amiga-Amiga.
   If instead it prints "The image does not read back as it was written",
   write down the whole line (it has an address and two values): MapROM is
   then off and nothing else has changed.

4. VERSION.  The Amiga boots from the floppy again.  The Shell window now
   shows:

     MapROM is ACTIVE:
     the Kickstart is read from the image in the board's memory.
     The Kickstart that runs: version (your file's), exec (your file's).

   Also look at the look of the screen: it is the other Kickstart's.

5. USE IT a little: list a directory (if your disk has commands), move the
   mouse, start something from another disk.  Report anything that is not
   as with the real ROM.

6. SECOND RESET.  Press Ctrl-Amiga-Amiga.  The Amiga boots again; the Shell
   window must show the same as in step 4 (ACTIVE, your file's version).

7. OFF.  Type:        maprom OFF
   Expected: "MapROM off: the Amiga resets now" and a restart.  After
   it the window shows the same as in step 1 (off, the socket ROM's
   version).

8. POWER-OFF.  Do step 3 again (LOAD), wait for step 4's text.  Then
   switch the Amiga off, wait ten seconds, switch it on.  The window must
   show step 1's text: MapROM is off after power-on, always.

If something goes wrong
-----------------------
- A black, coloured or blinking screen after step 3: note the colour,
  switch off, wait ten seconds, switch on.  The Amiga then starts from its
  own ROM.  Nothing is stored anywhere.
- Then try once more with another Kickstart file, and say which files you
  tried (version and size; `maprom CHECK` prints them).

What to report
--------------
For each step: what the window showed (a photo is fine), and for step 3
how long it took from Return to the restart.  Also: the Amiga model, the
ROM in its socket, the Kickstart file's version and size, which bitstream
is loaded, and what else is connected (memory, disks).

Licence
-------
No licence is stated for this project's own files for now: this is a
private test.  Please do not pass the folder on.
