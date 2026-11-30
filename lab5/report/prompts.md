# Lab 5 提示词记录

**实验者**：2313551-王海同、2413354-李文俊、2410248-戴康宁  
**日期**：2026-11-30  
**AI 工具**：Codex（OpenAI 桌面版）  
**说明**：以下 Prompt 按 Lab 5 的功能模块整理。实际实现中结合了 ucore 的 `kern/syscall`、`kern/process`、`kern/mm` 和 `kern/trap` 框架，并在 QEMU 4.1.1 上完成验证。

---

## 1. 用户态系统调用模块

### 1.1 Spec 提炼

需要实现：

- `exception_handler(struct trapframe *tf)`：识别 `CAUSE_USER_ECALL`，把 `epc` 前移 4 字节并调用 `syscall()`；
- `syscall(void)`：从 `current->tf->gpr` 中取系统调用号和参数，按编号分发；
- `sys_exit`、`sys_fork`、`sys_wait`、`sys_exec`、`sys_yield`、`sys_kill`、`sys_getpid`、`sys_putc`、`sys_pgdir`；
- 系统调用号与 `libs/unistd.h`、`user/libs/syscall.c` 中的用户态封装保持一致；
- 返回值写回 `tf->gpr.a0`；
- 非法编号不能被当作有效请求处理；
- 用户指针参数必须经过 `user_mem_check`。

### 1.2 实现 Prompt

```text
请阅读 ucore lab5 的 kern/trap/trap.c、kern/syscall/syscall.c、
kern/process/proc.c、libs/unistd.h 和 user/libs/syscall.c，理解 RISC-V 的
ecall 系统调用约定：a0 保存系统调用号，a1~a5 保存参数，返回值写回 a0。

请完成以下内容：
1. 在 exception_handler() 中处理 CAUSE_USER_ECALL：先把 tf->epc 加 4，
   再调用 syscall()，避免 sret 后重复执行 ecall。
2. 在 syscall() 中从 current->tf 取出 a0~a5，按 syscalls[] 表分发；
   检查编号范围，未实现/非法编号打印 trapframe 并 panic。
3. 实现 sys_exit、sys_fork、sys_wait、sys_exec、sys_yield、sys_kill、
   sys_getpid、sys_putc、sys_pgdir。
4. 所有返回值写回 tf->gpr.a0；fork 使用当前 trapframe 的 sp 作为
   do_fork 的 stack 参数。
5. 涉及用户指针的系统调用（wait/exec 等）通过 user_mem_check 验证。
6. 保留 lab5 注释，把 YOUR CODE 替换为 2413354。

请先画出“用户 ecall -> exception_handler -> syscall -> do_* -> sret”的
调用链，再给出完整代码和测试方法。
```

---

## 2. 创建并加载第一个用户进程

### 2.1 Spec 提炼

需要实现或完善：

- `init_main()`：创建 `user_main` 内核线程并等待用户进程退出；
- `alloc_proc()`：初始化 PCB 的所有字段，包括 lab5 新增的
  `wait_state`、`cptr`、`yptr`、`optr`；
- `kernel_thread()`：构造内核线程 trapframe；
- `do_wait()`：等待指定/任意子进程，处理僵尸态和父进程睡眠；
- `user_main()`：选择嵌入的用户程序，调用 `kernel_execve()`；
- `kernel_execve()`：准备好 trapframe 后进入 `__trapret`，最终 `sret` 到用户态；
- `do_execve()`：回收旧 `mm`，调用 `load_icode()` 装入新程序；
- `load_icode()`：解析 ELF、建立 `mm`/页表、复制代码和数据、建立用户栈、
  设置 `tf->gpr.sp = USTACKTOP`、`tf->epc = elf->e_entry`、`tf->status`
  清除 `SSTATUS_SPP` 并设置合适的 `SSTATUS_SPIE`。

### 2.2 实现 Prompt

```text
请阅读 ucore lab5 的 kern/process/proc.c、kern/mm/vmm.c、libs/elf.h
和 kern/trap/trapentry.S，理解从内核线程到第一个用户进程的启动链：
proc_init -> kernel_thread(init_main) -> init_main ->
kernel_thread(user_main) -> user_main -> kernel_execve -> do_execve ->
load_icode -> __trapret -> sret。

请完成：
1. alloc_proc() 初始化所有字段，尤其是 lab5 新增的 wait_state 和
   cptr/yptr/optr。
2. init_main() 创建 user_main，并调用 do_wait(0, NULL) 等待所有子进程。
3. user_main() 通过 KERNEL_EXECVE 或 KERNEL_EXECVE2 选择嵌入的用户程序。
4. kernel_execve() 不能只调用 do_execve()；需要构造/切换 trapframe，
   使执行流进入 __trapret，最终从 S 态返回 U 态。
5. do_execve() 先回收旧 mm，再 load_icode()。
6. load_icode() 解析 ELF 的 PT_LOAD 段，建立用户页表、复制代码/数据、
   清零 BSS、建立用户栈，并设置正确的 trapframe。
7. 说明 SSTATUS_SPP、SSTATUS_SPIE 对 sret 的影响。
8. 保留 lab5 注释，把 YOUR CODE 替换为 2413354。
```

---

## 3. 复制用户进程

### 3.1 Spec 提炼

需要实现：

- `do_fork(clone_flags, stack, tf)`：创建 PCB、内核栈、复制/共享 mm、
  copy_thread、分配 PID、插入哈希表和进程树、唤醒子进程；
- `copy_mm()`：`CLONE_VM` 时共享 mm，否则复制地址空间；
- `dup_mmap()`：按 VMA 复制地址区间；
- `copy_range()`：按页复制内容并建立目标页表映射；
- `do_fork` 失败时按相反顺序回滚。

### 3.2 实现 Prompt

```text
请阅读 ucore lab5 的 proc.c、vmm.c、pmm.c 和 sched.c，完成用户进程复制。

要求：
1. do_fork 按步骤 alloc_proc -> setup_kstack -> copy_mm -> copy_thread
   -> get_pid/hash_proc/set_links -> wakeup_proc；任何失败都按相反顺序回收。
2. copy_mm 判断 clone_flags & CLONE_VM：共享 mm 或 mm_create + setup_pgdir
   + dup_mmap。
3. dup_mmap 遍历父进程 VMA，调用 copy_range(to, from, start, end, share)。
4. copy_range 对每个存在的页：得到源 PTE 的权限，分配新页，memcpy 内容，
   在目标页表中建立映射；注意引用计数、错误回滚和 TLB 失效。
5. 解释普通 fork 为什么要复制页，而 CLONE_VM 线程可以共享页。
6. 保留 lab5 注释，把 YOUR CODE 替换为 2413354。
```

---

## 4. 进程退出、让出与终止

### 4.1 Spec 提炼

需要实现：

- `do_exit(error_code)`：释放 mm、页表、VMA；设置 `PROC_ZOMBIE` 和退出码；
  唤醒父进程；把子进程交给 initproc；调用 schedule；
- `do_yield()`：设置 `need_resched = 1`，让调度器重新选择；
- `do_kill(pid)`：把目标进程标记为退出/唤醒并触发调度；
- 不能允许 idleproc/initproc 退出；
- 父子关系、等待状态、僵尸回收必须与 `do_wait` 一致。

### 4.2 实现 Prompt

```text
请阅读 ucore lab5 的 proc.c 中 do_exit、do_wait、do_yield、do_kill，
完成进程生命周期控制。

要求：
1. do_exit 不能退出 idleproc 和 initproc；释放 current->mm，设置
   PROC_ZOMBIE、exit_code，唤醒等待的父进程，把孤儿子进程交给 initproc，
   最后 schedule。
2. do_yield 只设置 current->need_resched = 1，不直接切换。
3. do_kill 找到目标进程，若可终止则设置 PF_EXITING，必要时唤醒并触发调度。
4. 处理和 do_wait 的 WT_CHILD、PROC_ZOMBIE、remove_links、put_kstack、
   kfree 的配合。
5. 解释为什么 do_exit 后不能返回，以及为什么僵尸进程必须由父进程回收。
6. 保留 lab5 注释，把 YOUR CODE 替换为 2413354。
```

---

## 5. 分支任务：GDB 调试系统调用及返回

### 5.1 Spec 提炼

- 使用 RISC-V GDB 停在用户 `ecall`、内核 `syscall`、`__trapret`/`sret`；
- 观察 `a0/a1~a5`、`sepc`、`sstatus`、`scause` 的变化；
- 说明用户态到内核态、再回到用户态的完整路径。

### 5.2 实现/调试 Prompt

```text
请给出一个 GDB 调试 ucore RISC-V 系统调用及返回的流程。

目标：
1. 在用户程序执行 ecall 时停下，观察 a0 系统调用号和 a1~a5 参数；
2. 在 exception_handler 中观察 scause = CAUSE_USER_ECALL，epc 指向 ecall；
3. 进入 syscall 后观察 syscalls[] 分发和返回值写回 tf->gpr.a0；
4. 在 __trapret / sret 前后观察 sepc、sstatus.SPP、SSTATUS.SPIE；
5. 说明 ecall 后为什么要 tf->epc += 4，否则会重复执行 ecall；
6. 给出 break/hbreak、info registers、bt、x/i 等具体 GDB 命令。
```

---

## 6. 扩展任务：Copy-on-Write

### 6.1 Spec 提炼

- fork 时共享父进程物理页，并把父/子 PTE 写成只读；
- 任一方写页面时触发 page fault，在 `do_pgfault` 中分配新页并复制；
- 需要设计状态转换、测试用例和报告；
- COW 是可选大挑战。

### 6.2 实现 Prompt

```text
请为 ucore lab5 设计 Copy-on-Write：
1. fork 的 copy_range 不复制页，只增加引用计数并把父/子 PTE 清除 PTE_W；
2. do_pgfault 检测“页面存在但写权限缺失”的写 fault；
3. 若引用计数为 1，直接恢复写权限；否则分配新页、复制内容、更新 PTE；
4. 说明父进程/子进程/共享页/独占页的状态转换；
5. 设计测试：fork 后父子写同一变量、退出回收、引用计数、TLB 刷新。
```

> 本次主实验采用复制页的普通 fork 路径；代码中保留了 COW/共享页相关分支作为扩展基础，但主评分路径不依赖 COW。

---

## 7. 环境与 Bug 排查 Prompt

### 7.1 QEMU 版本差异

```text
我在 QEMU 10.2.1 上运行 lab5，check_boot_pgdir 中的用户页写入触发
store page fault，而 QEMU 4.1.1 上可以通过。请分析 RISC-V PTE 的
A/D 位、SUM 位、PTE_U 中间级权限和 QEMU 版本差异，给出兼容方案。
```

**处理**：使用 Lab 5 目标环境 QEMU 4.1.1 调试版运行；`pte_create` 增加
A/D 位，`pmm_init` 前设置 `SSTATUS_SUM`，并保留 `-kernel` 启动方式。

### 7.2 TLB 未刷新导致 spin/forktest 失败

```text
fork 后切换 satp 到子进程页表时，spin/forktest 出现 Instruction page fault，
但单进程 hello/exit 正常。请检查 lcr3 是否刷新 TLB，并分析 satp 写入与
sfence.vma 的关系。
```

**处理**：在 `lcr3()` 写 satp 后增加 `sfence.vma`，spin 和 forktest 恢复正常。

### 7.3 divzero 输出为 0

```text
user/divzero.c 中 1/zero 在 GCC 15 下被优化成 value is 0，
但测试期望 RISC-V 除零结果 -1。请给出不被编译器折叠的写法。
```

**处理**：使用内联汇编 `div` 指令，明确得到 RISC-V 的除零结果 -1。

### 7.4 编译错误

```text
kern/mm/kmalloc.c 中 kva2page(kva) 报 passing argument 1 makes pointer
from integer without a cast，请给出最小修复。
```

**处理**：改为 `kva2page((void *)kva)`。

### 7.5 shell 脚本 CRLF

```text
WSL 中执行 tools/grade.sh 报 “: not found” 或语法错误，文件可能是 CRLF。
```

**处理**：将 `tools/grade.sh` 规范化为 LF 换行。
