; RUN: llc --cangjie-pipeline -verify-machineinstrs -print-after=cj-barrier-lowering -o /dev/null %s 2>&1 | FileCheck %s
; RUN: sed 's/%b = getelementptr inbounds/%b = getelementptr/' %s | llc --cangjie-pipeline -print-after=cj-barrier-lowering -o /dev/null 2>&1 | FileCheck %s --check-prefix=WRAP
; RUN: sed 's/%b = getelementptr inbounds ptr, ptr addrspace(1) %%p/%b = getelementptr inbounds ptr, ptr addrspace(1) %other/' %s | llc --cangjie-pipeline -print-after=cj-barrier-lowering -o /dev/null 2>&1 | FileCheck %s --check-prefix=OTHER
target triple = "x86_64-unknown-linux-gnu"

; The call may change the thread's masks and overwrite either slot. Only
; the preheader heap hit survives. A miss must use the general accessor.
; CHECK-LABEL: define ptr addrspace(1) @pair(
; CHECK: [[BASE:%.*]] = freeze ptr addrspace(1) %p
; CHECK: [[HIT:%.*]] = and i1
; CHECK: loop:
; CHECK: br i1 [[HIT]], label %loadFast, label %cj.read.inheap.check
; CHECK: @CJ_MCC_LoadBarrierOnOopFieldPreloaded
; CHECK: call void @clobber
; CHECK: %b = getelementptr inbounds ptr, ptr addrspace(1) [[BASE]]
; CHECK: br i1 [[HIT]], label %loadFast{{[0-9]+}}, label %loadAccessor
; CHECK: load ptr addrspace(1), ptr addrspace(1) %b
; CHECK: load i64
; CHECK: @CJ_MCC_LoadBarrierOnOopFieldPreloaded
; CHECK: lshr i64 {{.*}}, 16
; CHECK: @CJ_MCC_ReadRefField
; WRAP-LABEL: @pair(
; WRAP: call void @clobber
; WRAP: load i64, ptr @g_cjHeapRangeStart
; OTHER-LABEL: @pair(
; OTHER: [[SECOND:%.*]] = freeze ptr addrspace(1) %other
; OTHER: [[HIT:%.*]] = and i1
; OTHER: call void @clobber
; OTHER: %b = getelementptr inbounds ptr, ptr addrspace(1) [[SECOND]]
; OTHER: br i1 [[HIT]],
define ptr addrspace(1) @pair(ptr addrspace(1) %p, ptr addrspace(1) %other, i64 %n) gc "cangjie" {
entry:
  br label %loop

loop:
  %i = phi i64 [ 0, %entry ], [ %next, %loop ]
  %a = getelementptr inbounds ptr, ptr addrspace(1) %p, i64 %i
  %value = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %p, ptr addrspace(1) %a)
  call void @clobber(ptr addrspace(1) %value)
  %next = add i64 %i, 1
  %b = getelementptr inbounds ptr, ptr addrspace(1) %p, i64 %next
  %second = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %p, ptr addrspace(1) %b)
  %done = icmp eq i64 %next, %n
  br i1 %done, label %exit, label %loop

exit:
  ret ptr addrspace(1) %second
}

; Relocation preserves the object's domain. Only that decision survives
; the statepoint. Reload the relocated slot and check its current color.
; CHECK-LABEL: define ptr addrspace(1) @relocated(
; CHECK-NOT: @g_cjHeapRangeStart
; CHECK: loop:
; CHECK: @g_cjHeapRangeStart
; CHECK: [[DOMAIN:%.*]] = phi i1
; CHECK: @llvm.cj.gc.statepoint
; CHECK: %moved = call ptr addrspace(1) @llvm.cj.gc.relocate
; CHECK: %after = getelementptr inbounds ptr, ptr addrspace(1) %moved
; CHECK: br i1 [[DOMAIN]],
; CHECK: load ptr addrspace(1), ptr addrspace(1) %after
; CHECK: load i64
; CHECK: @CJ_MCC_LoadBarrierOnOopFieldPreloaded
; CHECK: @CJ_MCC_ReadRefField(ptr addrspace(1) %moved, ptr addrspace(1) %after)
define ptr addrspace(1) @relocated(ptr addrspace(1) %p, i64 %n) gc "cangjie" {
entry:
  br label %loop

loop:
  %i = phi i64 [ 0, %entry ], [ %next, %loop ]
  %base = phi ptr addrspace(1) [ %p, %entry ], [ %moved, %loop ]
  %before = getelementptr inbounds ptr, ptr addrspace(1) %base, i64 %i
  %value = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %base, ptr addrspace(1) %before)
  %tok = call token (...) @llvm.cj.gc.statepoint(i64 1, i32 0, ptr elementtype(void ()) @checkpoint, i32 0, i32 0) [ "gc-live"(ptr addrspace(1) %base) ]
  %moved = call ptr addrspace(1) @llvm.cj.gc.relocate.p1(token %tok, i32 0, i32 0)
  %next = add i64 %i, 1
  %after = getelementptr inbounds ptr, ptr addrspace(1) %moved, i64 %next
  %second = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %moved, ptr addrspace(1) %after)
  %done = icmp eq i64 %next, %n
  br i1 %done, label %exit, label %loop

exit:
  ret ptr addrspace(1) %second
}

declare void @checkpoint()
declare token @llvm.cj.gc.statepoint(...)
declare ptr addrspace(1) @llvm.cj.gc.relocate.p1(token, i32 immarg, i32 immarg)
declare void @clobber(ptr addrspace(1))
declare ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1), ptr addrspace(1))
