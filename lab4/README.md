# Lab 4：进程管理——内核线程的创建、调度与切换

本目录包含操作系统实验四的代码与实验报告。

**小组成员：** 王海同（2313551）、李文俊（2413354）、戴康宁（2410248）

## 目录结构

```text
lab4_new/
├── kern/       # 内核源码（mm / process / schedule / trap / driver / init）
├── libs/       # RISC-V CSR、SBI 与基础库
├── tools/      # 构建、评分测试注入与 QEMU 启动脚本
├── report/     # 实验报告、提示词记录与截图
│   ├── report.md
│   ├── prompts.md
│   └── images/
├── Makefile
└── README.md
```

## 实现内容

- `kern/mm/pmm.c`：`page_init()` 物理内存探测，`page_insert` / `page_remove` / `page_remove_pte` 映射建立与撤销，`get_pte()` 中间级页表项权限修正。
- `kern/mm/default_pmm.c`：Best-Fit 连续物理页分配器与 `default_pmm_manager`。
- `kern/process/proc.c`：`alloc_proc`、`proc_init`、`kernel_thread`、`do_fork`、`copy_thread`、`copy_mm`、`cpu_idle`、`proc_run`。
- `kern/process/switch.S`：`switch_to`，保存与恢复 14 个被调用者保存寄存器。
- `kern/schedule/sched.c`：`schedule()`，FIFO 轮转加 idleproc 兜底。
- `kern/trap/trap.c`、`kern/trap/trapentry.S`：补回实验三的中断与异常处理、`RESTORE_ALL` 与 `jal trap`。
- `kern/init/entry.S`：启动页表增加 2 号 1G 恒等映射，`sp` 的设置补 `%lo`。

## 编译运行

需要 `riscv64-unknown-elf-gcc`、GNU binutils、`qemu-system-riscv64`、`make`、`python3` 和 `timeout`。

```bash
make clean
make
make qemu      # 交互运行，看到 To U: "Hello world!!"
make grade     # 注入测试并评分
```

本机验证结果（WSL2 / GCC 14.2.0 / QEMU 10.2.1 / OpenSBI 1.8）：

```text
-check PMM:                OK
-check Process Create:     OK
-check Schedule:           OK
Total Score: 30/30
```

## 实验报告

- [实验报告](report/report.md)（含两张实际运行截图）
- [提示词记录](report/prompts.md)
- 截图目录：`report/images/`

## 环境兼容说明

`Makefile` 与 `tools/grade.sh` 的内核加载参数由 `-device loader,file=bin/ucore.img,addr=0x80200000` 改为 `-kernel bin/ucore.img`，因为本机 OpenSBI 不会按 loader 指定的地址设置下一跳。`Makefile` 里的 GDB 改为自动探测，有 `riscv64-unknown-elf-gdb` 就用，没有则退回 `gdb-multiarch`。两处仅调整启动方式，测试项、得分条件与断言文本均未改动。
