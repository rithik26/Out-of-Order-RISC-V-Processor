.section .text
.globl _start
_start:
    la s0, scratch
    li s1, 32
    li s2, 100
    li s3, 17

loop:
    # Delayed store data. The byte load is disjoint; the word load overlaps.
    div t0, s2, s3
    sb t0, 0(s0)
    lbu t1, 1(s0)
    lw t2, 0(s0)

    # Delayed store base: the younger load must not assume non-aliasing.
    div t3, s3, s2
    add t3, s0, t3
    sh s2, 2(t3)
    lhu t4, 2(s0)
    lw t5, 4(s0)

    # Repeat across queue and ROB slot reuse.
    bne t4, zero, skip
    lw t6, 8(s0)
skip:
    addi s2, s2, 1
    addi s1, s1, -1
    bne s1, zero, loop
halt:
    slti x0, x0, -256

.section .data
.balign 16
scratch:
    .word 0x11223344, 0xaabbccdd, 0x55667788, 0
