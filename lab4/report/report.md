# 操作系统实验报告

## Lab 4：进程管理——内核线程的创建、调度与切换

| 项目 | 内容 |
|---|---|
| 实验名称 | Lab 4：进程管理 |
| 小组成员 | **2313551－王海同、2413354－李文俊、2410248－戴康宁** |
| 实验日期 | 2026 年 11 月 20 日 |
| 体系结构 | RV64 / RISC-V Supervisor 模式，Sv39 分页 |
| 代码目录 | `lab4_new/` |
| 实验报告 | `report/report.md` |
| 最终评分 | **30/30（WSL 实际运行截图）** |

### 小组分工

| 成员 | Lab 4 分工 |
|---|---|
| **2313551－王海同** | 练习 1：`page_insert` / `page_remove` / `page_remove_pte`；页表项权限与 TLB 一致性的分析 |
| **2413354－李文俊** | 练习 2：`alloc_proc` / `proc_init` / `kernel_thread` / `do_fork` / `copy_thread` / `copy_mm` |
| **2410248－戴康宁** | 练习 3：`cpu_idle` / `schedule` / `proc_run` / `switch_to`；WSL/QEMU 环境、评分验证、截图与报告整理 |

## 一、实验目的

1. 理解多级页表下"建立映射"和"撤销映射"需要维护哪些状态：页表项内容、物理页引用计数、TLB。
2. 理解内核线程的组成：进程控制块、内核栈、中断帧、上下文，以及它们之间的指针关系。
3. 掌握 `do_fork` 的失败回滚顺序，理解为什么 pid 分配和链表插入要放在关中断的临界区里。
4. 理解 ucore 用"伪造中断帧"造出线程第一次运行现场的做法，以及 `forkret → forkrets → __trapret` 这条链。
5. 理解 `switch_to` 只保存被调用者保存寄存器的原因，并在 QEMU 上观察调度确实发生。

## 二、实验环境与复现方法

| 项目 | 本次实际环境 |
|---|---|
| 宿主环境 | Windows + WSL2，Ubuntu 26.04.1 |
| 编译器 | `riscv64-unknown-elf-gcc` 14.2.0 |
| 模拟器 | `qemu-system-riscv64` 10.2.1 |
| 调试工具 | `gdb-multiarch` 17.1 |
| 固件 | OpenSBI v1.8 |
| 指令体系 | RV64，Sv39 地址翻译，QEMU `virt` 机器 |

```bash
cd lab4_new
make clean
make            # 生成 bin/kernel 与 bin/ucore.img
make qemu       # 交互运行
make grade      # 注入测试并评分
```

评分脚本原先把内核用 `-device loader,file=bin/ucore.img,addr=0x80200000` 加载，本机 OpenSBI 的 `Domain0 Next Address` 会显示为 `0`，内核不执行。把 `Makefile` 与 `tools/grade.sh` 的启动参数改成 `-kernel bin/ucore.img` 后恢复正常。另外 `Makefile` 里的 gdb 改成自动探测：有 `riscv64-unknown-elf-gdb` 就用它，没有则退回 `gdb-multiarch`，否则 `grade.sh` 会一直等不到断点。这两处只改启动方式，测试项、得分条件和断言文本都没有动。

![图 1：make qemu 启动到第一个内核线程输出](images/01_qemu.png)

## 三、整体执行链

本实验的代码沿着一条从单执行流内核到可调度多线程内核的链推进：

```
kern_init → pmm_init → pic_init / idt_init → vmm_init → proc_init → cpu_idle → schedule → proc_run → switch_to
```

前一半是准备运行环境。`kern_init` 在 `entry.S` 建立的 Sv39 页表上继续运行，清 `.bss`、从 DTB 取物理内存范围；`pmm_init` 里的 `page_init()` 把物理内存按页纳入管理，随后 `check_pgdir()` / `check_boot_pgdir()` 用 `page_insert` / `page_remove` 反复建映射、撤映射，检查页表项、引用计数和 TLB 是否一致；`idt_init` 把 `stvec` 指向 `__alltraps`，之后的中断和异常都能进入 C 语言的 `trap()`；`vmm_init` 建立 `mm_struct` / `vma_struct`，为后面描述地址空间准备结构；`kmalloc_init` 让内核能用 `kmalloc` 申请 `proc_struct` 这类小对象。

后一半是造出执行实体并让它跑起来。`proc_init` 用 `alloc_proc()` 得到一个干净 PCB，把当前现场包装成 idleproc，再用 `kernel_thread()` 造出 initproc。`kernel_thread` 手工拼一个 `trapframe` 模板交给 `do_fork`；`do_fork` 依次完成 PCB、内核栈、`copy_mm` 占位、`copy_thread`、链表与哈希登记、唤醒，任何一步失败都按相反顺序回收。`copy_thread` 把中断帧放到新线程内核栈顶，并把 `context.ra` 设成 `forkret`、`context.sp` 设成这个中断帧。之后 `cpu_idle` 在 `need_resched` 时调用 `schedule()`，`schedule()` 从 `proc_list` 里挑一个 `PROC_RUNNABLE`，`proc_run()` 更新 `current`、写 `satp`、调用 `switch_to()`。`switch_to` 只保存和恢复 `ra, sp, s0~s11` 这 14 个寄存器，`ra` 被恢复成 `forkret`，于是 `ret` 之后新线程从 `forkret` 开始，经 `forkret → forkrets(tf) → __trapret → sret → kernel_thread_entry → jalr s0` 执行到 `init_main`。

## 四、练习一：虚拟内存页操作

### 4.1 功能定位

骨架里只有 `get_pte()` 能定位页表项，还不能真正建立或撤销映射。`page_insert` / `page_remove` 补的就是这一步：决定某个线性地址对应哪一页物理内存，同时维护物理页引用计数、页表项内容和 TLB 三者的一致性。

### 4.2 实现

```c
int page_insert(pde_t *pgdir, struct Page *page, uintptr_t la, uint32_t perm)
{
    pte_t *ptep = get_pte(pgdir, la, 1);   // 允许按需创建中间级页表页
    if (ptep == NULL) return -E_NO_MEM;    // 中间层分配失败，直接返回
    page_ref_inc(page);
    if (*ptep & PTE_V) {
        struct Page *p = pte2page(*ptep);
        if (p == page)  page_ref_dec(page);   // 同一页重映射，撤销刚加的引用
        else            page_remove_pte(pgdir, la, ptep);  // 换页，先摘掉旧映射
    }
    *ptep = pte_create(page2ppn(page), PTE_V | perm);
    tlb_invalidate(pgdir, la);
    return 0;
}
```

`page_remove` 只做"查、有则删、无则返回"：

```c
void page_remove(pde_t *pgdir, uintptr_t la) {
    pte_t *ptep = get_pte(pgdir, la, 0);      // create=0，不新建页表
    if (ptep != NULL) page_remove_pte(pgdir, la, ptep);
}
```

`page_remove_pte` 里只有 `ref--` 到 0 才 `free_page`。清表项必须写 `*ptep = 0`，如果只改标志位，残留的 `PTE_U` / `PTE_W` 会让后面的检查失败。最后用 `tlb_invalidate` 只刷 `sfence.vma la` 这一条。

### 4.3 容易写错的地方

- 页表项内容要和实际映射一致，否则 `check_pgdir()` 里 `pte2page(*ptep) == p1` 断言失败。
- 引用计数要和映射数一致。多 1 页会泄漏洞，少 1 会在还有人使用时被提前回收。
- 每次改完页表都要刷 TLB。漏刷时测试会出现"页表已经改了、翻译还是旧的"的随机失败。
- `get_pte(..., 1)` 返回 NULL 时不能留下半完成的映射，这也是返回 `-E_NO_MEM` 前必须先判断的原因。

### 4.4 lab2 遗留的 page_init

`page_init()` 是实验二留下的工作，这里要迁回来：从 DTB 取物理内存范围，`npage = PPN(mem_end)`，Page 数组紧跟内核 `end` 之后，整段标 `PG_reserved`，真正的空闲区交给 `pmm_manager->init_memmap()` 建成空闲块链表。没有它，`pages` 是空指针，`alloc_page()` 立刻 panic。

## 五、练习二：进程创建与初始化

### 5.1 alloc_proc

```c
proc->state = PROC_UNINIT;  proc->pid = -1;  proc->runs = 0;
proc->kstack = 0; proc->need_resched = 0; proc->parent = NULL; proc->mm = NULL;
memset(&(proc->context), 0, sizeof(struct context));
proc->tf = NULL;
proc->pgdir = PADDR(boot_pgdir_va);   // 内核线程默认共享内核页表
proc->flags = 0;  memset(proc->name, 0, sizeof(proc->name));
```

每个字段都要有确定初值。`context` 必须清零，测试里检查的 `idleproc->context.ra == 0` 就是这一条。`pgdir` 要存页表根的物理地址，因为它后面会直接写进 `satp`。

### 5.2 proc_init

```c
list_init(&proc_list);
for (i = 0; i < HASH_LIST_SIZE; i++) list_init(hash_list + i);

idleproc = alloc_proc();  idleproc->pid = 0;  idleproc->state = PROC_RUNNABLE;
idleproc->kstack = (uintptr_t)bootstack;      // 复用启动栈，不再另分配
idleproc->need_resched = 1;                   // 立刻准备让出 CPU
set_proc_name(idleproc, "idle");  nr_process++;  current = idleproc;

int pid = kernel_thread(init_main, "Hello world!!", 0);
initproc = find_proc(pid);  set_proc_name(initproc, "init");
```

idleproc 不是 fork 出来的，它继承的是 `kern_init` 的现场，所以 `tf == NULL`、`context` 全 0、父进程为空。这三条也是测试断言的内容。

### 5.3 kernel_thread

```c
struct trapframe tf;  memset(&tf, 0, sizeof tf);
tf.gpr.s0 = (uintptr_t)fn;      // kernel_thread_entry: jalr s0
tf.gpr.s1 = (uintptr_t)arg;     // kernel_thread_entry: move a0, s1
tf.status = (read_csr(sstatus) | SSTATUS_SPP | SSTATUS_SPIE) & ~SSTATUS_SIE;
tf.epc   = (uintptr_t)kernel_thread_entry;
return do_fork(clone_flags | CLONE_VM, 0, &tf);
```

`status` 的三位都有用处：`SPP=1` 让 `sret` 回到 S 态而不是 U 态；`SPIE=1` 保证 `sret` 之后中断重新打开；`SIE=0` 保证恢复现场的过程本身不被打断。

### 5.4 do_fork

整个过程分六步：`alloc_proc()`；`setup_kstack()` 分配 2 页内核栈；`copy_mm()` 占位，`proc->mm = NULL`；`copy_thread()` 布置 tf 与 context；关中断后 `get_pid / hash_proc / list_add / nr_process++`；最后 `wakeup_proc()` 置 `PROC_RUNNABLE` 并返回 pid。

失败时按相反顺序回滚：栈分配失败就 `kfree(proc)`，后面的步骤失败再补上 `put_kstack(proc)`。第 5 步必须放在临界区里：`get_pid()` 要遍历 `proc_list`，如果登记到一半被时钟中断打断并切走，另一个线程可能拿到同一个 pid。

### 5.5 copy_thread

```c
proc->tf = (struct trapframe *)(proc->kstack + KSTACKSIZE - sizeof(struct trapframe));
*(proc->tf) = *tf;                                   // 拷贝模板
proc->tf->gpr.sp = (esp == 0) ? (uintptr_t)proc->tf : esp;
proc->tf->gpr.a0 = 0;                                // 子进程"返回值"为 0
proc->context.ra = (uintptr_t)forkret;
proc->context.sp = (uintptr_t)(proc->tf);
```

中断帧放在内核栈最高处，之后栈向下增长不会覆盖它。`context.sp` 直接指向中断帧，所以 `forkrets` 里 `move sp, a0` 之后，`__trapret` 就能按"栈顶即中断帧"的位置恢复所有寄存器。

### 5.6 第一次运行的链路

```
switch_to → ret → forkret → forkrets(tf) → __trapret
      → 从 tf 恢复 s0/s1/sepc/sstatus → sret
      → kernel_thread_entry: move a0,s1; jalr s0
      → 执行 fn(arg)，返回后 jal do_exit
```

## 六、练习三：调度与上下文切换

### 6.1 cpu_idle

```c
void cpu_idle(void) { while (1) if (current->need_resched) schedule(); }
```

它是 idleproc 的执行主体，也是本实验唯一的调度点。

### 6.2 schedule

```c
current->need_resched = 0;
last = (current == idleproc) ? &proc_list : &(current->list_link);
le = last;
do {
    if ((le = list_next(le)) != &proc_list) {
        next = le2proc(le, list_link);
        if (next->state == PROC_RUNNABLE) break;
    }
} while (le != last);
if (next == NULL || next->state != PROC_RUNNABLE) next = idleproc;
next->runs++;
if (next != current) proc_run(next);
```

从 idleproc 出发时从头扫，从普通线程出发时从自己的下一个位置扫，一圈没找到就回退到 idleproc。这三种情况和实验说明里的 FIFO 轮转要求一致。

### 6.3 proc_run

```c
local_intr_save(intr_flag);
current = proc;
write_csr(satp, ((uint64_t)SATP_MODE_SV39 << 60) | (next->pgdir >> RISCV_PGSHIFT));
flush_tlb();
switch_to(&(prev->context), &(next->context));
local_intr_restore(intr_flag);
```

`libs/riscv.h` 里的 `lsatp()` 是 Sv32 遗留写法，只写 32 位，MODE 也不对。Sv39 下要按 `enable_paging()` 的写法自己拼 `satp`：MODE=8 放最高位，后面 44 位放页表根物理页号。

### 6.4 switch_to

```asm
switch_to:                    # a0 = &from->context, a1 = &to->context
    STORE ra,  0*REGBYTES(a0)     # context 布局：ra, sp, s0..s11
    STORE sp,  1*REGBYTES(a0)
    STORE s0,  2*REGBYTES(a0)
    ...
    LOAD ra,   0*REGBYTES(a1)
    LOAD sp,   1*REGBYTES(a1)
    ...
    ret
```

只保存 14 个寄存器，是因为切换发生在一个 C 函数调用内部：`t0~t6`、`a0~a7` 这些调用者保存寄存器由编译器按 ABI 处理，我们只需要管被调用者保存寄存器。`ret` 用到的 `ra` 已经换成 `to->context.ra`，所以"返回"去的是新线程的入口。

## 七、三个练习的验收口径

练习 1（PMM）：`la` 要稳定映射到 `page`，权限位等于 `perm`，`page->ref` 正确加一，TLB 对应项失效；只有中间级页表页分配失败时才返回 `-E_NO_MEM`；同一页重复映射不能凭空加引用，换页时旧页引用必须减一；`page_remove` 对未映射地址安静返回。

练习 2（进程创建）：`alloc_proc` 各字段有确定初值，`pgdir` 是页表根物理地址；`proc_init` 之后 `proc_list` / `hash_list` 就绪，idleproc 的 pid、状态、栈、`need_resched` 正确，`current` 指向 idleproc，initproc 的 pid 为 1、父进程为 idleproc；`kernel_thread` 能把 `(fn, arg)` 变成首次运行的 trapframe；`do_fork` 六步顺序正确、失败反向回收、pid 与链表操作在临界区；`copy_thread` 的 tf 落在内核栈顶，`context.ra = forkret`、`context.sp = tf`、`a0 = 0`；`copy_mm` 只占位。

练习 3（调度）：`cpu_idle` 在 `need_resched` 时调度；`schedule` 选 RUNNABLE，找不到退回 idleproc；`proc_run` 的 `current` 更新、`satp` 切换、`switch_to` 都在关中断下完成；`switch_to` 只保存和恢复 `ra, sp, s0~s11`，偏移与 `struct context` 严格对应。

## 八、调试中遇到的问题

| # | 现象 | 根因 | 解决 |
|---|---|---|---|
| 1 | `default_pmm.c:3: fatal error: best_fit_pmm.h: No such file` | 骨架 include 了一个仓库里不存在的头文件，实验二的 best-fit 实现没有随骨架带过来 | 删掉这个 include，把 Best-Fit 分配器直接实现在 `default_pmm.c` 里，末尾补 `default_pmm_manager` 实例，`check` 指向 `basic_check + best_fit_check` |
| 2 | 用 First-Fit 时 `best_fit_check` 在 `assert(p0 + 4 == p1)` 失败 | First-Fit 命中低地址的 2 页块，测试要求挑最小的够用块 | 遍历整条空闲链表，取 `property >= n` 中最小者；仍按地址升序插入，保证释放后能合并 |
| 3 | `implicit declaration of function 'page_init'`，之后 `alloc_page()` panic | 实验二的 `page_init()` 在实验四骨架里被删空，`pages` / `npage` 没有初始化 | 迁回 `page_init()`：DTB 取范围、`npage = PPN(mem_end)`、Page 数组紧跟 `end`、整段 `SetPageReserved`、空闲区 `init_memmap` |
| 4 | 打开分页后内核没有输出，OpenSBI 打印 `Next Address = 0` | 本机 OpenSBI 不认 `-device loader` 指定的加载地址；另外 `entry.S` 只映射了 511 号 1G 大页，`csrw satp` 之后 PC 还停在物理地址 `0x802000xx` | 启动参数改成 `-kernel bin/ucore.img`；启动页表增加 2 号 1G 恒等映射，`sp` 的设置补上 `%lo` |
| 5 | `make grade` 三项全是 `no $qemu_out` | `grade.sh` 用 `-S -gdb` 起 QEMU，本机没有交叉 gdb，QEMU 一直暂停 | 安装 `gdb-multiarch`，并在 `Makefile` 里做 GDB 自动探测 |
| 6 | `implicit declaration of interrupt_handler/exception_handler` | 实验三的 `trap.c` 只留了注释，`trap()` 却在调用这两个函数 | 补回实验三的实现：按 `scause` 最高位判中断，定时器分支重装时钟，异常分支按压缩指令长度推进 `sepc` |
| 7 | 新线程第一次切换过去就跑飞，`sepc` 指向 0 | 把 `context.ra` 设成了 `kernel_thread_entry`，跳过了 `forkret → forkrets`，trapframe 没有被装进 `sp` | `context.ra = forkret`，`context.sp = proc->tf` |

排查顺序上，先看 panic 前最后一行输出，确定是哪个 `check_*` 没过；断言失败时用 `objdump -d bin/kernel` 反查地址，或在 gdb 里 `p *current` 看 PCB 字段；页表问题先用 `print_pgdir()` 打印映射表，分清是没建映射还是 TLB 没刷；调度问题先确认 `current`、`need_resched`、`proc->state` 三者的组合是否合法。

## 九、与 OS 原理的对照

`struct proc_struct` 对应进程控制块。原理课说 PCB 是进程存在的唯一标志，本实验的 PCB 只有状态、pid、内核栈、上下文、mm 和页表，没有文件表、信号和权限，是一个瘦身版。

状态机方面，实验把"运行"和"就绪"合并成 `PROC_RUNNABLE`，单核下同一时刻只有一个线程在跑，所以不需要再区分；原理课通常把两者分开。

线程概念上，实验里的线程是共享内核页表的执行实体，原理课的线程还要共享文件、信号等资源，这部分在本实验里没有。

上下文切换对应 callee-saved 约定。原理课强调切换开销，这里只保存 14 个寄存器，正好体现了靠 ABI 省掉一半寄存器的做法。

`copy_thread` 伪造 trapframe 对应进程首次运行的现场。原理课讲 fork 复制父进程的 PCB 和地址空间，实验里对内核线程用一份手工模板代替父进程现场，`forkret → forkrets → __trapret` 把"恢复现场"复用成"启动新线程"。

`page_insert` / `page_remove` 对应页表管理、引用计数和反向映射。原理课讲页表项格式和 TLB，实验额外强调引用计数这一层：同一物理页有多处映射时，要等最后一个引用消失才能回收。

`mm_struct` / `vma_struct` 对应虚拟地址空间的描述。原理课的 VMA 用于缺页时判断地址该不该有映射，本实验只建结构，不触发缺页。

预映射与按需分页的差别是本实验和原理课差距最大的一点：实验是先把页表建好再访问，demand paging 是访问时才发现没有映射。

`local_intr_save/restore` 对应临界区的实现。原理课讲原子性可以靠硬件指令、关中断或锁，实验只用了关中断这一种，也没有考虑多核。

## 十、本实验没有覆盖的内容

1. 缺页异常与页面置换：`do_pgfault` 只有声明，`check_pgfault` 被注释掉，FIFO / Clock 等算法没有实现。
2. 用户进程与系统调用：只有内核线程，没有 U 态，没有 `syscall`，`fork/exec/wait/exit` 的语义都不完整。
3. 进程同步与互斥：没有信号量、管程、条件变量，只有关中断。
4. 死锁：没有资源分配图、银行家算法和锁序分析。
5. 抢占式调度与优先级：只有一个调度点，FIFO 且不按时间片抢占，多级反馈队列、优先级反转、实时调度都没有。
6. 写时复制：`copy_mm` 是空的。
7. 多核与内存一致性：全程单 hart，`sfence.vma` 也只刷本地。
8. 进程间通信与文件系统：骨架里没有 `kern/fs`。
9. 僵尸进程回收与进程树管理：`parent/child` 字段有了，但没有 `wait`，也没有孤儿进程托孤。

## 十一、扩展练习

### 11.1 local_intr_save / local_intr_restore

```c
static inline bool __intr_save(void) {
    if (read_csr(sstatus) & SSTATUS_SIE) { intr_disable(); return 1; }
    return 0;
}
static inline void __intr_restore(bool flag) { if (flag) intr_enable(); }
#define local_intr_save(x)   do { x = __intr_save(); } while (0)
#define local_intr_restore(x) __intr_restore(x);
```

`intr_disable()` 是 `clear_csr(sstatus, SSTATUS_SIE)`，`intr_enable()` 是 `set_csr`。关键在于退出时要不要恢复中断：如果进临界区之前本来就是关的，退出时不能擅自打开，否则内层提前开中断会破坏外层的原子性，参数 `x` 就是用来记住这件事的。`sstatus.SIE` 是全局开关，关掉后定时器中断仍会在 `sip` 里挂起，只是不进入 trap，所以恢复之后会立刻补上，中断不会丢，只是延后。另外 `local_intr_restore` 宏末尾带分号，写在 `if (...) local_intr_restore(x);` 这种单语句里要留意，本实验都放在块语句中使用。

### 11.2 Sv32 / Sv39 / Sv48

| 模式 | 虚拟地址位宽 | 级数 | 每级索引位 | 页表项大小 | 单页页表项数 | 物理地址位宽 |
|---|---|---|---|---|---|---|
| Sv32 | 32 | 2 | 10 + 10 | 4 B | 1024 | 34 |
| Sv39 | 39 | 3 | 9 + 9 + 9 | 8 B | 512 | 56 |
| Sv48 | 48 | 4 | 9 × 4 | 8 B | 512 | 56 |

三种模式的做法一致：多级页表，每级用一段索引位，叶表项给出物理页号，页内偏移直接透传；页表基址都在 `satp` 里，翻译过程逐级取表项、判 V、取下一级页表物理页。差别在级数、索引位宽、PTE 大小和 `satp` 的 MODE 编码，物理地址位宽也不同。同一套查表逻辑在 Sv32 下走两段、Sv39 下走三段、Sv48 下走四段。

## 十二、运行与评分

### 12.1 复现步骤

```bash
cd lab4_new
make clean
make
make qemu
make grade
```

适配本机环境的两处改动见第二节说明，均不涉及判定条件。

### 12.2 评分输出

`make qemu` 跑到第一个内核线程的输出见图 1，`make grade` 的结果如下：

```text
  -check PMM:                                OK
  -check Process Create:                     OK
  -check Schedule:                           OK
Total Score: 30/30
```

![图 2：make grade 三项 OK，30/30](images/02_grade_30.png)

串口最后那条 `kernel panic at kern/process/proc.c:209: process exit!!` 是预期行为：本实验的 `do_exit()` 还是 `panic` 占位，`init_main` 打印完就"退出"，回收与退出逻辑要到后续实验才实现。

### 12.3 三个测试检查的内容

| 测试 | 注入位置 | 检查点 |
|---|---|---|
| `test_lab4_pmm_basic` | `pmm_init` 末尾 | 映射建立后 `pte2page == p1`、`page_ref == 1`；重复映射同一页引用不涨；换页后旧页引用归零；重复 `page_remove` 不报错；`nr_free_pages()` 不泄漏 |
| `test_lab4_process_create` | `proc_init` 末尾 | `current == idleproc`；idleproc 的 pid、状态、栈、父进程、mm、tf、runs、flags、context 符合继承现场的语义；initproc 的 pid 为 1、父进程为 idleproc、`context.ra/sp` 非 0 |
| `test_lab4_schedule` | `init_main` 开头 | 再创建两个内核线程，反复 `schedule()` 后两个线程都真正跑过，即切换和首次运行链路成立 |
