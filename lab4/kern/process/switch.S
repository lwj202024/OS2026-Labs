#include <riscv.h>

//lab4 function3 2313551
/*
 * switch_to(from, to) - 保存 from 被调用者保存寄存器，恢复 to 的寄存器现场
 *   a0 = &from->context, a1 = &to->context
 * struct context 的布局是 ra, sp, s0..s11，共 14 个 8 字节单元，
 * 所以第 i 个字段的偏移就是 i * REGBYTES。
 */
.text
.globl switch_to
switch_to:
    # ---- 保存 from 的现场 ----
    STORE ra,  0*REGBYTES(a0)
    STORE sp,  1*REGBYTES(a0)
    STORE s0,  2*REGBYTES(a0)
    STORE s1,  3*REGBYTES(a0)
    STORE s2,  4*REGBYTES(a0)
    STORE s3,  5*REGBYTES(a0)
    STORE s4,  6*REGBYTES(a0)
    STORE s5,  7*REGBYTES(a0)
    STORE s6,  8*REGBYTES(a0)
    STORE s7,  9*REGBYTES(a0)
    STORE s8, 10*REGBYTES(a0)
    STORE s9, 11*REGBYTES(a0)
    STORE s10,12*REGBYTES(a0)
    STORE s11,13*REGBYTES(a0)

    # ---- 恢复 to 的现场 ----
    LOAD ra,   0*REGBYTES(a1)
    LOAD sp,   1*REGBYTES(a1)
    LOAD s0,   2*REGBYTES(a1)
    LOAD s1,   3*REGBYTES(a1)
    LOAD s2,   4*REGBYTES(a1)
    LOAD s3,   5*REGBYTES(a1)
    LOAD s4,   6*REGBYTES(a1)
    LOAD s5,   7*REGBYTES(a1)
    LOAD s6,   8*REGBYTES(a1)
    LOAD s7,   9*REGBYTES(a1)
    LOAD s8,  10*REGBYTES(a1)
    LOAD s9,  11*REGBYTES(a1)
    LOAD s10, 12*REGBYTES(a1)
    LOAD s11, 13*REGBYTES(a1)

    # ra 已被恢复成 to->context.ra（新线程是 forkret），ret 即"回到"新线程
    ret
