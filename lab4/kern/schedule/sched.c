#include <list.h>
#include <sync.h>
#include <proc.h>
#include <sched.h>
#include <assert.h>

void
wakeup_proc(struct proc_struct *proc) {
    assert(proc->state != PROC_ZOMBIE && proc->state != PROC_RUNNABLE);
    proc->state = PROC_RUNNABLE;
}

//lab4 function3 2313551
// schedule - FIFO 调度：在 proc_list 里找下一个 PROC_RUNNABLE，然后切换过去
void
schedule(void) {
    bool intr_flag;
    list_entry_t *le, *last;
    struct proc_struct *next = NULL;

    local_intr_save(intr_flag);          // 选线程与切换 current 必须原子
    {
        current->need_resched = 0;       // 先把本次调度请求消化掉

        // 起点：当前是 idleproc 时从链表头开始（给所有线程平等机会），
        // 否则从当前线程的下一个位置开始，形成轮转（Round-Robin）
        last = (current == idleproc) ? &proc_list : &(current->list_link);
        le = last;
        do {
            if ((le = list_next(le)) != &proc_list) {
                next = le2proc(le, list_link);
                if (next->state == PROC_RUNNABLE) {
                    break;
                }
            }
        } while (le != last);

        if (next == NULL || next->state != PROC_RUNNABLE) {
            next = idleproc;             // 没有就绪线程时用 idleproc 保底
        }

        next->runs ++;
        if (next != current) {
            proc_run(next);              // 真正完成 current / 页表 / 上下文切换
        }
    }
    local_intr_restore(intr_flag);
}


