#include <stdio.h>
#include <ulib.h>

volatile int zero;

int
main(void) {
    // GCC optimizes 1/zero as undefined behavior and may fold it to 0.
    // Use an explicit RISC-V division so the hardware result (-1 for /0)
    // matches the lab test.
    int one = 1, z = zero, result;
    asm volatile("div %0, %1, %2" : "=r"(result) : "r"(one), "r"(z));
    cprintf("value is %d.\n", result);
    panic("FAIL: T.T\n");
}

