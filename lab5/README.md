# Lab 5：用户程序

本目录包含操作系统实验五的完整代码、实验报告和提示词记录。

## 目录结构

```text
lab5/
├── kern/       # 内核：mm / process / schedule / syscall / trap / driver / init
├── libs/       # RISC-V CSR、SBI 与基础库
├── user/       # 用户程序与用户库
├── tools/      # 构建、评分和调试脚本
├── report/     # 实验报告与提示词记录
├── Makefile
└── README.md
```

## 实现内容

- `kern/syscall/syscall.c`：`syscall()` 分发和 `sys_exit/fork/wait/exec/yield/kill/getpid/putc/pgdir`。
- `kern/trap/trap.c`：`CAUSE_USER_ECALL` 异常处理。
- `kern/trap/trapentry.S`：用户态/内核态双向 `SAVE_ALL`/`RESTORE_ALL`，`__trapret`，`kernel_execve_ret`。
- `kern/process/proc.c`：`alloc_proc`、`do_fork`、`copy_mm`、`kernel_execve`、`do_execve`、`load_icode`、`do_exit`、`do_wait`、`do_yield`、`do_kill`。
- `kern/mm/pmm.c`：`get_pte`、`page_insert`、`page_remove`、`copy_range`。
- `kern/mm/vmm.c`：用户写 fault 与 COW 相关处理。
- `libs/riscv.h`：`lcr3()` 写 `satp` 后执行 `sfence.vma`，保证进程切换后的 TLB 一致。

## 环境与编译

本实验使用 QEMU 4.1.1 调试版验证：

```text
/root/qemu-debug/qemu-4.1.1/riscv64-softmmu/qemu-system-riscv64
```

```bash
cd lab5
make clean
make QEMU=/root/qemu-debug/qemu-4.1.1/riscv64-softmmu/qemu-system-riscv64
make qemu QEMU=/root/qemu-debug/qemu-4.1.1/riscv64-softmmu/qemu-system-riscv64
```

## 评分

```bash
make grade QEMU=/root/qemu-debug/qemu-4.1.1/riscv64-softmmu/qemu-system-riscv64
```

本机结果：

```text
Total Score: 130/130
```

## 实验报告

- [实验报告](report/report.md)
- [提示词记录](report/prompts.md)

## 环境说明

- QEMU 10.2.1 在 `check_boot_pgdir` 的用户页写入处会触发 `store page fault`，与 QEMU 4.1.1 的 PTE A/D/U 处理不同；本实验按 Lab 5 目标版本使用 QEMU 4.1.1。
- `lcr3()` 中增加 `sfence.vma`，修复 `spin`/`forktest` 因旧 TLB 映射导致的 Instruction page fault。
- `user/divzero.c` 使用显式 `div` 指令，避免 GCC 15 把 `1/zero` 优化成 0。
