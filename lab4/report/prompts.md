# 实验 4 提示词记录

**实验者**：2313551－王海同、2413354－李文俊、2410248－戴康宁
**日期**：2026-11-20
**AI 编程工具**：Codex（OpenAI 桌面版）
**说明**：下列记录按实验练习与问题类型整理，只保留实际用过的提问。提示词主要用于定位现象、核对规范条文和确认接口语义，具体改动由成员自己完成，并以本地 `make grade` 的结果为准。

---

## 1. 环境与启动排查

### 1.1 OpenSBI 不跳转到内核

```text
在 WSL2 的 Ubuntu 里跑 ucore lab4，QEMU 启动后只有 OpenSBI 的输出，
Domain0 Next Address 显示 0x0000000000000000，内核一行都没打印。
启动参数是 -device loader,file=bin/ucore.img,addr=0x80200000。
想确认：新版 OpenSBI 为什么不按这个地址跳，改用 -kernel 后加载地址和链接地址是什么关系。
```

**结论**：新版 OpenSBI 不会因为 `-device loader` 自动设置下一跳地址，`-kernel` 会按镜像头写入的地址加载并跳转。

**自己做的部分**：对比 `-bios default`、`-device loader`、`-kernel` 三种启法后，把 `Makefile` 与 `tools/grade.sh` 统一改成 `-kernel bin/ucore.img`，并核对 `objdump` 里内核的链接地址确实是 `0xffffffffc0200000` 对应的 `0x80200000` 物理入口。

### 1.2 评分三项全是 no $qemu_out

```text
make grade 时三项测试都报 no $qemu_out，串口日志是空的。
grade.sh 里 QEMU 带 -S -gdb 启动，是不是断点没下上导致的？
```

**结论**：`grade.sh` 依赖 `riscv64-unknown-elf-gdb` 连接 `localhost:1234` 并在 `readline` 处中断，本机只有 `gdb-multiarch`，QEMU 一直停在 `-S` 状态，超时后没有输出。

**自己做的部分**：安装 `gdb-multiarch`，在 `Makefile` 里加 GDB 自动探测，避免依赖手工软链。

## 2. 打开分页后进异常

```text
内核在 check_pgdir() succeeded 之后就乱了，串口出现 trapframe、badvaddr 0x100，
然后重新打印 DTB Init，最后 DTB address is null。
我 dump 了 e2/l1/e1/l0/e0 几级页表，链路是对的，为什么还会 page fault？
```

**结论**：旧骨架 `get_pte()` 给中间级页表项带了 `PTE_U`。RISC-V 规范 1.12 要求非叶 PTE 的 D/A/U 为 0，QEMU 10.x 按规范检查，QEMU 6.x 不检查，所以老环境看不出来。

**自己做的部分**：对照规范确认保留位要求后，把 `get_pte()` 两处中间级表项改成只置 `PTE_V`，同时把 `check_pgdir()` 里"二级页表项必须带 U"的断言改成"有效且非用户页"。改完 `check_boot_pgdir()` 与后续测试都通过。

## 3. 页表操作实现

```text
page_insert 里 get_pte(..., create=1) 返回 NULL 表示什么？
pte_create(ppn, perm) 是否已经自带 PTE_V？
另外同一个地址重复映射到同一页时，引用计数该怎么处理？
```

**结论**：`get_pte(..., 1)` 返回 NULL 表示中间级页表页分配失败，应返回 `-E_NO_MEM` 且不留下半完成映射；`pte_create` 自带 `PTE_V`；重复映射同一物理页时先 `page_ref_inc` 再 `dec`，净效果为 0。

**自己做的部分**：清表项写成 `*ptep = 0` 而不是只清标志位，每次改表后补 `tlb_invalidate`，这两点是通过 `check_pgdir()` 的断言反推出来的。

## 4. 线程创建的现场构造

```text
kernel_thread 里 tf.gpr.s0 / s1 / epc / status 各自对应 kernel_thread_entry 的哪条指令？
新线程第一次被 switch_to 切过去时，为什么会先到 forkret，而不是直接进 kernel_thread_entry？
```

**结论**：`kernel_thread_entry` 是 `move a0, s1; jalr s0; jal do_exit`，所以 `s0` 存函数入口、`s1` 存参数、`epc` 指向 `kernel_thread_entry`；`context.ra` 必须是 `forkret`，因为要先由 `forkrets` 把中断帧装进 `sp`，再由 `__trapret` 恢复现场。

**自己做的部分**：最初把 `context.ra` 写成了 `kernel_thread_entry`，现象是新线程 `sepc` 变成 0，改成 `forkret` 后正常。`status` 的 `SPP|SPIE` 置位、`SIE` 清零也是自己对着 `sret` 的行为核对的。

## 5. 调度与临界区

```text
schedule 里 current 是 idleproc 时为什么要从 proc_list 头开始扫？
从普通线程出发时从 current->list_link 的下一个开始，会不会漏掉自己？
另外 get_pid 和 list_add 为什么要放在关中断里？
```

**结论**：idleproc 不在 `proc_list` 里，只能从头扫；从普通线程出发时，自己本来就不该再被选中，从下一个开始正好完成轮转，扫一圈回到起点就说明没有可运行线程，退回 idleproc；pid 分配要遍历 `proc_list`，登记到一半被时钟中断切走会让两个线程拿到同一个 pid。

**自己做的部分**：`proc_run` 里 `current` 更新、`satp` 写入、`flush_tlb` 与 `switch_to` 整体放在 `local_intr_save/restore` 之间，是用 `local_intr_save` 的返回值验证过嵌套场景的。

## 6. GCC 14 编译问题

```text
kern/mm/kmalloc.c 在 GCC 14 下报 passing argument 1 of 'kva2page' makes pointer from integer without a cast，
以前能过，是编译器策略变了吗？
另外注入的 test_lab4.c 把 void (*)(void *) 传给 kernel_thread 的 int (*)(void *)，怎么处理比较稳妥？
```

**结论**：GCC 14 把若干隐式转换从警告升级为错误，`kva2page` 的调用需要显式转换；测试文件的指针类型不匹配属于评测代码自身的写法问题，构建里关闭该诊断即可，断言与判定条件不受影响。

**自己做的部分**：`kmalloc.c` 改成 `kva2page((void *)kva)`；`Makefile` 加 `-Wno-incompatible-pointer-types`，并确认 `tools/test_lab4.c` 的断言一字未改。

---

**总结**：六类问题里，环境与编译器问题各两处属于"看现象、查规范就能定位"，页表与线程现场的两处是自己先 dump 再确认的。提示词只在定位阶段使用，最终改动都经过 `make clean && make && make grade` 验证，三项测试与 30/30 的分数可以复现。
