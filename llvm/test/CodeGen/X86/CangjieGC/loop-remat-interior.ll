; RUN: llc --cangjie-pipeline -verify-machineinstrs -print-after=cj-barrier-lowering -o /dev/null %s 2>&1 | FileCheck %s

target triple = "x86_64-unknown-linux-gnu"

; Cache an interior interval as an integer. On a move outside the interval
; check the actual slot again, even if the initial payload was in the heap.
; CHECK-LABEL: define ptr addrspace(1) @walk(
; CHECK: [[INIT:%.*]] = ptrtoint ptr addrspace(1) %cj.loop.base to i64
; CHECK: [[BLOCK:%.*]] = lshr i64 [[INIT]], 6
; CHECK-DAG: icmp ugt i64 [[BLOCK]],
; CHECK-DAG: icmp ult i64 [[BLOCK]],
; CHECK: [[KEY:%.*]] = select i1 %cj.loop.interior, i64 [[BLOCK]], i64 -1
; CHECK: loop:
; CHECK: [[BASE:%.*]] = freeze ptr addrspace(1) %payload
; CHECK: [[ADDR:%.*]] = ptrtoint ptr addrspace(1) [[BASE]] to i64
; CHECK: [[CURRENT:%.*]] = lshr i64 [[ADDR]], 6
; CHECK: icmp eq i64 [[CURRENT]], [[KEY]]
; CHECK: %slot = getelementptr inbounds ptr, ptr addrspace(1) [[BASE]], i64 %i
; CHECK: br i1 %cj.loop.hit, label %loadFast{{.*}}, label %cj.read.inheap.check
; CHECK: @__cj_heap_range_scan_slow
; CHECK: load ptr addrspace(1), ptr addrspace(1) %slot
; CHECK: cj.loadbadmask{{.*}} = load
; CHECK: @CJ_MCC_LoadBarrierOnOopFieldPreloaded
; CHECK: @CJ_MCC_ReadRefField
; CHECK: @llvm.cj.gc.statepoint
define ptr addrspace(1) @walk(ptr addrspace(1) %holder, i64 %n) gc "cangjie" {
entry:
  %base = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %holder, ptr addrspace(1) %holder), !cj.heap.slot !0
  %first = getelementptr ptr, ptr addrspace(1) %base, i64 1
  br label %loop

loop:
  %owner = phi ptr addrspace(1) [ %base, %entry ], [ %next, %loop ]
  %payload = phi ptr addrspace(1) [ %first, %entry ], [ %remat, %loop ]
  %i = phi i64 [ 0, %entry ], [ %inc, %loop ]
  %slot = getelementptr inbounds ptr, ptr addrspace(1) %payload, i64 %i
  %value = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %owner, ptr addrspace(1) %slot)
  %sp = call token (...) @llvm.cj.gc.statepoint(i64 1, i32 0, ptr elementtype(void ()) @poll, i32 0, i32 0) [ "gc-live"(ptr addrspace(1) %owner, ptr addrspace(1) %value) ]
  %next = call ptr addrspace(1) @llvm.cj.gc.relocate.p1(token %sp, i32 0, i32 0)
  %result = call ptr addrspace(1) @llvm.cj.gc.relocate.p1(token %sp, i32 1, i32 1)
  %remat = getelementptr ptr, ptr addrspace(1) %next, i64 1
  %inc = add i64 %i, 1
  %done = icmp eq i64 %inc, %n
  br i1 %done, label %exit, label %loop

exit:
  ret ptr addrspace(1) %result
}

declare void @poll()
declare token @llvm.cj.gc.statepoint(...)
declare ptr addrspace(1) @llvm.cj.gc.relocate.p1(token, i32 immarg, i32 immarg)
declare ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1), ptr addrspace(1))
!0 = !{}
