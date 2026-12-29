| romsave: writes the 512 KB at $F80000 to RAM:kick.rom, for maprom LOAD (see mapkick)
| romsave: writes the 512 KB at $F80000 to RAM:kick.rom, prints OK or FAIL
	.text
	move.l	4.w,%a6
	lea	dosn(%pc),%a1
	moveq	#0,%d0
	jsr	-552(%a6)
	tst.l	%d0
	beq	9f
	move.l	%d0,%a6
	lea	fn(%pc),%a0
	move.l	%a0,%d1
	move.l	#1006,%d2
	jsr	-30(%a6)
	move.l	%d0,%d4
	beq	8f
	move.l	%d4,%d1
	move.l	#0xF80000,%d2
	move.l	#524288,%d3
	jsr	-48(%a6)
	move.l	%d0,%d5
	move.l	%d4,%d1
	jsr	-36(%a6)
	cmp.l	#524288,%d5
	bne	8f
	lea	ok(%pc),%a0
	bra	7f
8:	lea	bad(%pc),%a0
7:	move.l	%a0,%d1
	jsr	-948(%a6)
	move.l	%a6,%a1
	move.l	4.w,%a6
	jsr	-414(%a6)
9:	moveq	#0,%d0
	rts
dosn:	.asciz	"dos.library"
fn:	.asciz	"RAM:kick.rom"
ok:	.asciz	"romsave: RAM:kick.rom written, 524288 bytes\n"
bad:	.asciz	"romsave: FAIL\n"
	.balign 4
