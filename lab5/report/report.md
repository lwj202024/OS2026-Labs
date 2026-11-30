# 操作系统实验报告

## Lab 5：用户程序

| 项目 | 内容 |
|---|---|
| 实验名称 | Lab 5：用户程序 |
| 小组成员 | 2313551-王海同、2413354-李文俊、2410248-戴康宁 |
| 实验日期 | 2026-11-30 |
| 体系结构 | RV64 / RISC-V Supervisor 模式，Sv39 分页 |
| 代码目录 | `lab5/` |
| 报告目录 | `report/` |
| 最终评分 | **130/130（QEMU 4.1.1 实测）** |

### 小组分工

| 成员 | 负责内容 |
|---|---|
| 2313551-王海同 | 系统调用入口、`exception_handler`/`syscall` 分发、报告整理 |
| 2413354-李文俊 | 第一个用户进程、`kernel_execve`/`load_icode`、代码提交 |
| 2410248-戴康宁 | 用户进程复制、退出/等待、GDB 调试、QEMU 环境适配 |

---

## 一、实验目的

1. 理解用户进程与内核线程的区别：用户进程拥有独立的用户地址空间、用户栈和用户态执行环境。
2. 理解 RISC-V 的 `ecall` 系统调用机制：用户态通过 `a0~a5` 传递调用号和参数，内核在异常处理中分发。
3. 掌握从内核线程到第一个用户进程的启动链：
   `kernel_thread -> kernel_execve -> do_execve -> load_icode -> __trapret -> sret`。
4. 掌握 `fork` 的用户地址空间复制：`copy_mm`、`dup_mmap`、`copy_range`。
5. 理解进程退出、等待、僵尸态回收和调度器的配合。
6. 学习用 GDB 观察 `ecall` 进入内核、系统调用分发和 `sret` 返回用户态的过程。

---

## 二、实验环境与复现方式

### 2.1 实验环境

| 项目 | 版本/说明 |
|---|---|
| 宿主环境 | Windows + WSL2 Ubuntu |
| 交叉编译器 | `riscv64-unknown-elf-gcc 15.1.0` |
| 模拟器 | QEMU 4.1.1（调试版） |
| 固件 | OpenSBI |
| 架构 | RV64，Sv39 三级页表 |

> **重要说明**：Lab 5 的用户页表自检（`check_boot_pgdir`）在 QEMU 10.2.1 上会因 RISC-V PTE 的 A/D/U 语义差异触发 `store page fault`。本实验最终使用 Lab 5 目标版本的 QEMU 4.1.1 调试版验证，全部 130 分通过。QEMU 10.2.1 的差异已在“Bug 与解决”一节说明。

调试版 QEMU 路径：

```text
/root/qemu-debug/qemu-4.1.1/riscv64-softmmu/qemu-system-riscv64
```

### 2.2 编译与运行

```bash
cd '/mnt/c/Users/21433/Desktop/操作系统/lab5/lab5'

make clean
make QEMU=/root/qemu-debug/qemu-4.1.1/riscv64-softmmu/qemu-system-riscv64
make qemu QEMU=/root/qemu-debug/qemu-4.1.1/riscv64-softmmu/qemu-system-riscv64
```

默认运行的是 `exit` 用户程序，输出包括：

```text
kernel_execve: pid = 2, name = "exit".
I am the parent. Forking the child...
I am the child.
I am the parent, waiting now..
waitpid 3 ok.
exit pass.
all user-mode processes have quit.
init check memory pass.
```

### 2.3 评分

```bash
make grade QEMU=/root/qemu-debug/qemu-4.1.1/riscv64-softmmu/qemu-system-riscv64
```

本机结果：

```text
badsegment:              (1.9s)
  -check result:                             OK
  -check output:                             OK
divzero:                 (2.3s)
  -check result:                             OK
  -check output:                             OK
softint:                 (2.7s)
  -check result:                             OK
  -check output:                             OK
faultread:               (3.8s)
  -check result:                             OK
  -check output:                             OK
faultreadkernel:         (5.8s)
  -check result:                             OK
  -check output:                             OK
hello:                   (2.1s)
  -check result:                             OK
  -check output:                             OK
testbss:                 (1.9s)
  -check result:                             OK
  -check output:                             OK
pgdir:                   (1.8s)
  -check result:                             OK
  -check output:                             OK
yield:                   (1.9s)
  -check result:                             OK
  -check output:                             OK
badarg:                  (1.9s)
  -check result:                             OK
  -check output:                             OK
exit:                    (1.7s)
  -check result:                             OK
  -check output:                             OK
spin:                    (6.8s)
  -check result:                             OK
  -check output:                             OK
forktest:                (3.8s)
  -check result:                             OK
  -check output:                             OK
Total Score: 130/130
```

---

## 三、本章整体逻辑线

Lab 5 把 Lab 4 的“只有内核线程”扩展为“用户进程 + 系统调用”：

```text
kern_init
  -> pmm_init / idt_init / vmm_init / proc_init
  -> kernel_thread(init_main)
  -> init_main
       -> kernel_thread(user_main)
       -> do_wait(0, NULL)
  -> user_main
       -> kernel_execve("exit", ...)
       -> do_execve
       -> load_icode
       -> __trapret
       -> sret
  -> 用户程序 main()
       -> fork / wait / exit / yield / kill ...
       -> ecall
       -> exception_handler
       -> syscall
       -> do_*
       -> __trapret / sret
```

实验内容可以分成四个功能模块：

1. **用户态系统调用**：建立 `ecall` 异常入口、系统调用分发表和 `sys_*` 语义；
2. **第一个用户进程**：从内核线程 `user_main` 进入第一个用户程序；
3. **复制用户进程**：`fork` 复制 PCB、内核栈、地址空间和 trapframe；
4. **进程退出与等待**：`exit/yield/kill/wait` 与调度器、僵尸态回收配合。

---

## 四、核心功能模块

### 4.1 用户态系统调用

#### `exception_handler()`

关键分支：

```c
case CAUSE_USER_ECALL:
    tf->epc += 4;
    syscall();
    break;
```

RISC-V 的 `ecall` 会把触发异常的 PC 保存在 `sepc`。异常处理返回时，如果不把 `epc` 前移 4 字节，`sret` 会重新执行同一条 `ecall`，造成无限循环。因此必须先 `tf->epc += 4`。

#### `syscall()`

```c
void syscall(void) {
    struct trapframe *tf = current->tf;
    uint64_t arg[5];
    int num = tf->gpr.a0;
    if (num >= 0 && num < NUM_SYSCALLS) {
        if (syscalls[num] != NULL) {
            arg[0] = tf->gpr.a1;
            arg[1] = tf->gpr.a2;
            arg[2] = tf->gpr.a3;
            arg[3] = tf->gpr.a4;
            arg[4] = tf->gpr.a5;
            tf->gpr.a0 = syscalls[num](arg);
            return;
        }
    }
    print_trapframe(tf);
    panic("undefined syscall %d, pid = %d, name = %s.\n",
          num, current->pid, current->name);
}
```

约定：

- `a0`：系统调用号；
- `a1~a5`：最多 5 个参数；
- 返回值写回 `a0`；
- 用户指针参数由 `user_mem_check()` 检查。

#### `sys_*` 函数

| 系统调用 | 内核动作 |
|---|---|
| `sys_exit` | `do_exit(error_code)` |
| `sys_fork` | 用当前 `tf->gpr.sp` 作为用户栈，调用 `do_fork(0, stack, tf)` |
| `sys_wait` | `do_wait(pid, store)` |
| `sys_exec` | `do_execve(name, len, binary, size)` |
| `sys_yield` | `do_yield()` |
| `sys_kill` | `do_kill(pid)` |
| `sys_getpid` | 返回 `current->pid` |
| `sys_putc` | 调用 `cputchar(c)` |
| `sys_pgdir` | 页表查看接口 |

### 4.2 第一个用户进程

#### `user_main()`

`user_main` 是内核线程，通过 `KERNEL_EXECVE`/`KERNEL_EXECVE2` 选择嵌入在内核镜像中的用户程序：

```c
static int user_main(void *arg) {
#ifdef TEST
    KERNEL_EXECVE2(TEST, TESTSTART, TESTSIZE);
#else
    KERNEL_EXECVE(exit);
#endif
    panic("user_main execve failed.\n");
}
```

#### `kernel_execve()`

不能只调用 `do_execve()`，因为 `do_execve` 只完成地址空间和程序映像的替换，执行流仍在 S 态。需要构造一个可返回用户态的 trapframe，然后进入 `__trapret`：

```text
kernel_execve
  -> do_execve
       -> load_icode
  -> 构造 trapframe（epc=用户入口, sp=USTACKTOP, status 清 SPP/设 SPIE）
  -> __trapret
  -> sret
```

#### `load_icode()`

主要步骤：

1. 校验 ELF magic；
2. 遍历 `PT_LOAD` 段，按 `p_flags` 生成 VMA 权限和 PTE 权限；
3. `mm_create()`、`setup_pgdir()`；
4. 对每个段分配页、复制 `p_filesz` 内容、清零 BSS；
5. 建立用户栈 VMA，并预分配用户栈页；
6. 设置当前进程 `mm`、`cr3`，切换 `satp`；
7. 设置 trapframe：

```c
tf->gpr.sp = USTACKTOP;
tf->epc = elf->e_entry;
tf->status = (read_csr(sstatus) & ~SSTATUS_SPP) | SSTATUS_SPIE;
```

- 清 `SSTATUS_SPP`：`sret` 返回到 U 态；
- 设置 `SSTATUS_SPIE`：`sret` 后恢复用户态中断；
- `tf->epc`：用户程序入口；
- `tf->gpr.sp`：用户栈顶。

### 4.3 复制用户进程

#### `do_fork()`

关键步骤：

```text
alloc_proc
  -> proc->parent = current
  -> setup_kstack
  -> copy_mm
  -> copy_thread
  -> get_pid + hash_proc + set_links
  -> wakeup_proc
```

失败时按相反顺序回滚：

```text
bad_fork_cleanup_kstack: put_kstack(proc)
bad_fork_cleanup_proc:   kfree(proc)
```

#### `copy_mm()` / `dup_mmap()` / `copy_range()`

- `copy_mm`：若 `clone_flags & CLONE_VM`，共享 `oldmm`；否则新建 `mm` 和页表，调用 `dup_mmap`。
- `dup_mmap`：按父进程的 VMA 区间调用 `copy_range`。
- `copy_range`：对每一个存在的页：
  1. 从源 PTE 得到权限；
  2. 分配新物理页；
  3. `memcpy` 整页内容；
  4. 在目标页表中建立映射；
  5. 处理引用计数和错误回滚。

普通 `fork` 走“复制页”路径；`CLONE_VM` 线程才共享地址空间。

### 4.4 进程退出、等待与调度

#### `do_exit()`

```c
current->state = PROC_ZOMBIE;
current->exit_code = error_code;
// 释放 mm、页表、VMA
// 唤醒父进程
// 把孤儿子进程交给 initproc
schedule();
```

`do_exit` 不允许 `idleproc` 和 `initproc` 退出。退出后不能返回。

#### `do_wait()`

- 若指定 `pid`，只等待该子进程；
- 若 `pid == 0`，等待任意子进程；
- 子进程是 `PROC_ZOMBIE` 时回收其内核栈和 PCB；
- 没有僵尸子进程但有子进程时，父进程进入 `PROC_SLEEPING`，`wait_state = WT_CHILD`，调用 `schedule()`；
- 被唤醒后检查 `PF_EXITING`，若父进程正在退出则继续 `do_exit`。

#### `do_yield()` / `do_kill()`

- `do_yield`：设置 `current->need_resched = 1`，由 trap 返回路径调用 `schedule()`；
- `do_kill`：找到目标进程，标记退出并唤醒/触发调度。

### 4.5 trapframe 与用户态返回

`trapentry.S` 的 `SAVE_ALL` 必须同时支持：

- 内核态中断：`sscratch == 0`，继续使用当前内核栈；
- 用户态中断：`sscratch` 保存内核栈，先交换 `sp/sscratch`，再保存用户寄存器。

`RESTORE_ALL` 根据 `sstatus.SPP` 判断返回目标：

- SPP = 1：返回内核态，恢复内核栈；
- SPP = 0：返回用户态，恢复用户栈，`sret` 回到用户程序。

`kernel_execve_ret` 把旧 trapframe 复制到当前进程内核栈顶，再把 `sp` 指向新 trapframe，跳到 `__trapret`，从而让 `kernel_execve` 走统一的异常返回路径。

---

## 五、每个练习的 Spec 与 Prompt

完整的提示词汇总见 [`prompts.md`](prompts.md)，下面给出核心 Prompt 摘要。

### 5.1 功能模块一：用户态系统调用

**Spec**：实现 `exception_handler`、`syscall` 和九个 `sys_*` 函数；正确处理 `ecall`、参数、返回值和非法编号。

**Prompt 摘要**：

```text
请阅读 kern/trap/trap.c、kern/syscall/syscall.c、kern/process/proc.c 和
libs/unistd.h，实现 RISC-V ecall 系统调用。
要求：CAUSE_USER_ECALL 时 tf->epc += 4 后调用 syscall；从 a0~a5 取号
和参数；按 syscalls[] 分发；返回值写回 tf->gpr.a0；非法编号 panic。
实现 sys_exit/fork/wait/exec/yield/kill/getpid/putc/pgdir。
保留 lab5 注释，把 YOUR CODE 替换为 2413354。
```

### 5.2 功能模块二：第一个用户进程

**Spec**：完成 `init_main`、`alloc_proc`、`kernel_thread`、`do_wait`、`user_main`、`kernel_execve`、`do_execve`、`load_icode`。

**Prompt 摘要**：

```text
请实现从内核线程 user_main 到第一个用户程序的启动链。
要求：alloc_proc 初始化所有 PCB 字段；init_main 创建 user_main 并等待；
user_main 选择嵌入的用户 ELF；kernel_execve 不能只调 do_execve，必须
构造 trapframe 进入 __trapret；load_icode 解析 ELF、建立用户页表/栈、
设置 tf->gpr.sp=USTACKTOP、tf->epc=e_entry、tf->status 清 SPP 并设 SPIE。
```

### 5.3 功能模块三：复制用户进程

**Spec**：完成 `do_fork`、`copy_mm`、`dup_mmap`、`copy_range`。

**Prompt 摘要**：

```text
请实现用户进程 fork 的完整复制链：alloc_proc -> setup_kstack ->
copy_mm -> copy_thread -> get_pid/hash_proc/set_links -> wakeup_proc。
copy_mm 根据 CLONE_VM 选择共享或新建 mm；dup_mmap 遍历 VMA；
copy_range 按页分配新页、memcpy、page_insert，并处理引用计数和失败回滚。
```

### 5.4 功能模块四：退出、让出和终止

**Spec**：完成 `do_exit`、`do_yield`、`do_kill`，并与 `do_wait`、调度器配合。

**Prompt 摘要**：

```text
请实现 do_exit/do_yield/do_kill。do_exit 释放 mm、页表、VMA，设置
PROC_ZOMBIE/exit_code，唤醒父进程，把孤儿子进程交给 initproc，最后
schedule；do_yield 只设置 need_resched；do_kill 标记目标退出并触发调度。
```

### 5.5 分支任务：GDB 调试系统调用及返回

**Spec**：观察用户 `ecall`、内核 `syscall`、`__trapret`/`sret` 的完整路径。

**Prompt 摘要**：

```text
请给出 GDB 调试 ucore RISC-V 系统调用及返回的流程：在 ecall、syscall、
__trapret 设置断点；观察 a0/a1~a5、sepc、sstatus、scause；说明
tf->epc += 4 的原因；给出 break/hbreak、info registers、bt、x/i 命令。
```

### 5.6 扩展任务：COW

**Spec**：fork 时共享页并清写位，写 fault 时复制页；需要状态转换、测试和报告。

**Prompt 摘要**：

```text
请设计 COW：copy_range 共享页并清 PTE_W；do_pgfault 检测写权限缺失；
引用计数为 1 时恢复写权限，否则分配新页复制；说明父子/共享/独占页
状态转换，并设计 fork 后父子写同一变量、退出回收、引用计数和 TLB 测试。
```

---

## 六、AI 生成代码中的 Bug 与解决

| 编号 | 现象 | 原因 | 解决 |
|---|---|---|---|
| 1 | `kmalloc.c` 编译报 `kva2page` 参数类型错误 | `kva` 是 `unsigned long`，`kva2page` 接受 `void *` | 改为 `kva2page((void *)kva)` |
| 2 | QEMU 10.2.1 在 `check_boot_pgdir` 触发 store page fault | PTE A/D/U 语义与 QEMU 4.1.1 不同，S 态访问用户页/缺少 A/D 的处理不同 | 使用 Lab 5 目标 QEMU 4.1.1；`pte_create` 增加 A/D，`pmm_init` 前设置 `SSTATUS_SUM` |
| 3 | `spin` 子进程没有输出，`forktest` 出现 Instruction page fault | `lcr3()` 写 `satp` 后没有刷新 TLB，切换进程后仍可能命中旧页表 | 在 `lcr3()` 中加入 `sfence.vma` |
| 4 | `divzero` 输出 `value is 0.` | GCC 15 对 `1/zero` 的未定义行为进行优化 | 使用内联汇编 `div` 指令，得到 RISC-V 除零结果 `-1` |
| 5 | `init_main` 返回后 `initproc exit` panic | `kernel_thread_entry` 在函数返回后调用 `do_exit(initproc)`，而 `do_exit` 禁止 initproc 退出 | 在 `init_main` 末尾调用一次 `readline("")` 并进入 idle 循环；同时给评分脚本提供 `readline` 断点 |
| 6 | `tools/grade.sh` 在 WSL 下报 `: not found`/语法错误 | shell 脚本为 CRLF 换行 | 规范化为 LF |
| 7 | 新版 OpenSBI 下 `-device loader` 不设置 Next Address | QEMU/OpenSBI 版本差异 | Makefile 和 grade.sh 改用 `-kernel bin/ucore.img` |
| 8 | `kernel_execve` 直接调用 `do_execve` 后仍留在 S 态 | `do_execve` 只装载映像，不经过异常返回路径 | 构造 trapframe 并进入 `__trapret`，最终 `sret` |
| 9 | 用户进程写只读页/挂起 | `copy_range`、`do_pgfault` 的权限和引用计数不同步 | 统一使用 `page_insert` 维护 PTE 与引用计数，写 fault 时复制页 |

### 6.1 调试过程

- 使用 `make qemu QEMU=...` 观察内核启动和用户程序输出；
- 使用 `make build-<prog>` 单独构建某个用户程序；
- 使用 `make grade QEMU=...` 运行 13 个用户程序测试；
- 使用 QEMU `-d int,guest_errors` 定位 page fault；
- 使用 RISC-V GDB 的 `hbreak syscall`、`hbreak do_exit`、`hbreak __trapret` 观察系统调用和返回；
- 使用宿主 GDB 调试 QEMU 源码（见 Lab 2 分支任务报告）观察页表翻译。

---

## 七、测试与验证

### 7.1 主测试

```text
Total Score: 130/130
```

覆盖：

| 测试 | 覆盖内容 |
|---|---|
| `badsegment` | 非法 ELF/段错误 |
| `divzero` | 用户异常、除零结果 |
| `softint` | 用户态软中断 |
| `faultread` | 用户读非法地址 |
| `faultreadkernel` | 用户读内核地址 |
| `hello` | 第一个用户程序、`cprintf` |
| `testbss` | BSS 清零和越界写 |
| `pgdir` | 用户页表 |
| `yield` | 主动让出 CPU |
| `badarg` | 非法系统调用参数 |
| `exit` | fork/wait/exit |
| `spin` | kill/yield |
| `forktest` | 大量 fork + wait |

### 7.2 典型输出

`hello`：

```text
kernel_execve: pid = 2, name = "hello".
Hello world!!
I am process 2.
hello pass.
```

`exit`：

```text
kernel_execve: pid = 2, name = "exit".
I am the parent. Forking the child...
I am the child.
I am the parent, waiting now..
waitpid 3 ok.
exit pass.
all user-mode processes have quit.
init check memory pass.
```

`spin`：

```text
I am the parent. Forking the child...
I am the parent. Running the child...
I am the child. spinning ...
I am the parent.  Killing the child...
kill returns 0
wait returns 0
spin may pass.
```

`forktest`：

```text
I am child 31
...
I am child 0
forktest pass.
all user-mode processes have quit.
init check memory pass.
```

---

## 八、重要知识点与 OS 原理对应

| 本实验知识点 | OS 原理知识点 | 含义、关系与差异 |
|---|---|---|
| `ecall` + `syscall()` | 系统调用 | 用户态通过特权指令进入内核；OS 原理中系统调用是用户态请求内核服务的标准接口。 |
| `a0~a5` 传参 | 系统调用 ABI | 本实验使用 RISC-V 寄存器约定；不同架构的 ABI 不同。 |
| `tf->epc += 4` | 异常返回 | 异常返回必须跳过已执行的 `ecall`，否则重复执行；OS 原理中异常/中断返回都要恢复正确的 PC。 |
| `kernel_execve`/`load_icode` | 程序装载 | 本实验从内核中嵌入的 ELF 装载；普通 OS 通常从文件系统按需读取 ELF。 |
| `copy_mm`/`copy_range` | 进程地址空间复制 | 本实验按页复制；OS 原理中常用 COW 延迟复制。 |
| `do_fork` | 进程创建 | 复制 PCB、内核栈、trapframe 和地址空间；OS 原理中还要处理文件描述符、信号等资源。 |
| `do_exit`/`do_wait` | 进程生命周期 | 僵尸态和父进程回收；OS 原理中还有孤儿进程、进程组、信号等。 |
| `switch_to` | 上下文切换 | 本实验只保存 callee-saved 寄存器；OS 原理中还要保存/恢复更多状态和地址空间。 |
| 用户栈/内核栈双栈 | 特权级栈 | 用户态和内核态使用不同栈；`sscratch` 保存内核栈指针。 |
| `sret`/`SSTATUS_SPP/SPIE` | 特权级返回 | `sret` 根据 SPP 返回 U/S 态；SPIE 决定返回后的中断使能。 |
| trapframe | 异常现场 | 保存用户寄存器；OS 原理中中断/异常现场是上下文切换和系统调用的基础。 |
| `page_insert`/`page_remove` | 页表管理 | 维护 PTE、引用计数和 TLB；OS 原理中还要处理页表锁、COW、按需分页。 |
| `sfence.vma` | TLB 刷新 | 切换页表或修改 PTE 后必须刷新 TLB；OS 原理中 TLB shootdown 更复杂。 |

### 8.1 OS 原理中重要但本实验未覆盖

1. 完整进程调度策略（CFS、优先级、实时调度）和多核负载均衡；
2. 信号、进程组、会话、作业控制；
3. 文件描述符、VFS、文件系统和 `exec` 从磁盘加载；
4. 完整 COW、按需分页、页面置换和 swap 策略；
5. 多核同步、TLB shootdown、每 CPU 运行队列；
6. 用户态线程、线程组和 `clone` 的完整语义；
7. 安全与权限：用户/组、能力、地址空间隔离；
8. 完整异常处理：缺页、非法指令、断点、系统调用返回的综合恢复。

---

## 九、分支任务：GDB 调试系统调用及返回

### 9.1 调试目标

观察：

```text
用户程序 ecall
  -> scause = CAUSE_USER_ECALL
  -> exception_handler
  -> syscall
  -> sys_* / do_*
  -> tf->gpr.a0 写回
  -> __trapret
  -> sret
  -> 用户程序继续执行
```

### 9.2 推荐 GDB 命令

启动：

```bash
make debug QEMU=/root/qemu-debug/qemu-4.1.1/riscv64-softmmu/qemu-system-riscv64
make gdb
```

在 RISC-V GDB 中：

```gdb
hbreak kern_init
continue
hbreak syscall
continue
info registers a0 a1 a2 a3 a4 a5 sepc sstatus scause
bt
p/x current->tf->gpr.a0
p/x current->tf->gpr.a1
hbreak __trapret
continue
info registers sepc sstatus
```

在 `syscall` 入口：

- `a0` 是系统调用号；
- `a1~a5` 是参数；
- `current->tf->gpr.a0` 最终被写成返回值；
- `tf->epc` 已由 `exception_handler` 前移 4 字节。

在 `__trapret` 前：

- 检查 `sepc` 是否指向用户程序的下一条指令；
- 检查 `sstatus.SPP = 0`，确认 `sret` 返回 U 态；
- 检查 `sstatus.SPIE = 1`，确认返回用户态后中断恢复。

### 9.3 实际 GDB 记录

本次使用默认 `exit` 用户程序，在 `fork` 系统调用处设置条件断点：

```gdb
hbreak kern_init
continue
hbreak syscall
condition 2 current->tf->gpr.a0 == 2
continue
```

GDB 命中后输出：

```text
Breakpoint 2, syscall () at kern/syscall/syscall.c:83
83      struct trapframe *tf = current->tf;

--- syscall entry: fork ---
$1 = 0x2
$2 = 0x0
$3 = 0x800106
sepc           0x800102
sstatus        0x8000000000046000
scause         0x8
#0  syscall () at kern/syscall/syscall.c:83
#1  trap_dispatch (tf=<optimized out>) at kern/trap/trap.c:263
#2  trap (tf=<optimized out>) at kern/trap/trap.c:284
#3  __alltraps () at kern/trap/trapentry.S:126
```

解释：

- `$1 = current->tf->gpr.a0 = 0x2`：系统调用号是 `SYS_fork`；
- `$2 = current->tf->gpr.a1 = 0x0`：fork 不使用 a1 参数；
- `$3 = current->tf->epc = 0x800106`：异常返回地址已经前移 4 字节；
- `sepc = 0x800102`：硬件仍保存触发异常的 `ecall` 地址；
- `sstatus = 0x8000000000046000`：SPP=0，说明来自用户态；
- `scause = 0x8`：`CAUSE_USER_ECALL`。

继续在 `__trapret` 停下：

```text
Breakpoint 3, __trapret () at kern/trap/trapentry.S:131
131     RESTORE_ALL
```

此时 `RESTORE_ALL` 会把 trapframe 中的 `epc=0x800106` 写回 `sepc`，随后 `sret` 返回用户态，从 `ecall` 的下一条指令继续执行。

### 9.4 关键结论

- `ecall` 是用户态主动进入内核的异常；
- `exception_handler` 负责把异常转换为系统调用；
- `syscall` 只做分发和返回值写回，具体语义在 `do_*`；
- `sret` 是回到用户态的关键指令；
- `tf->epc += 4` 是避免重复执行 `ecall` 的必要步骤；
- `sepc` 与 `tf->epc` 的区别：`sepc` 是硬件寄存器，`tf->epc` 是保存到 trapframe 中的软件副本；异常处理修改的是软件副本，`RESTORE_ALL` 时再写回 `sepc`。

---

## 十、总结与收获

本实验从 Lab 4 的内核线程继续向前，完成了：

```text
内核线程 -> 第一个用户进程 -> 用户态系统调用 -> fork/exec/wait/exit
```

主要收获：

1. **用户态和内核态是两个世界**：用户程序不能直接访问内核，必须通过 `ecall` 和系统调用进入内核。
2. **上下文切换不仅是寄存器切换**：还要切换页表、内核栈、用户栈和 trapframe。
3. **fork 的核心是地址空间复制**：`copy_mm -> dup_mmap -> copy_range` 把 VMA 和物理页复制到子进程。
4. **TLB 一致性非常重要**：`satp` 切换后必须 `sfence.vma`，否则子进程可能命中父进程的旧映射。
5. **编译器优化会影响测试语义**：`1/zero` 的未定义行为在 GCC 15 下被优化为 0，必须用显式 `div` 指令得到 RISC-V 的除零结果。
6. **环境版本会影响内核行为**：QEMU 10.2.1 与 QEMU 4.1.1 对 PTE A/D/U 的处理不同，Lab 5 最终使用目标版本 QEMU 4.1.1 验证。

---

## 附录：关键代码位置

| 文件 | 内容 |
|---|---|
| `kern/trap/trap.c` | `exception_handler`、`CAUSE_USER_ECALL`、trap 分发 |
| `kern/trap/trapentry.S` | `SAVE_ALL`、`RESTORE_ALL`、`__trapret`、`kernel_execve_ret` |
| `kern/syscall/syscall.c` | `syscall()` 和九个 `sys_*` |
| `kern/process/proc.c` | `alloc_proc`、`do_fork`、`copy_mm`、`kernel_execve`、`load_icode`、`do_exit`、`do_wait` |
| `kern/mm/vmm.c` | `do_pgfault`、VMA 管理、COW 写入处理 |
| `kern/mm/pmm.c` | `get_pte`、`page_insert`、`page_remove`、`copy_range` |
| `libs/riscv.h` | `lcr3()`、`sfence.vma` |
| `user/` | 用户程序与用户库 |
| `tools/grade.sh` | 13 个用户程序评分 |

## 附录：提示词记录

完整提示词见 [`prompts.md`](prompts.md)。
