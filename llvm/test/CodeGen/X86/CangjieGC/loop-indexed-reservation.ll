; RUN: llc --cangjie-pipeline -verify-machineinstrs -print-after=cj-barrier-lowering -o /dev/null %s 2>&1 | FileCheck %s

target triple = "x86_64-unknown-linux-gnu"

; The payload is rematerialized after a poll. Hoist the bounds, but
; classify the actual indexed address and test its color on every trip.
; CHECK-LABEL: define ptr addrspace(1) @walk(
; CHECK: [[START:%.*]] = load i64, ptr @g_cjHeapRangeStart
; CHECK: [[END:%.*]] = load i64, ptr @g_cjHeapRangeEnd
; CHECK: [[SIZE:%.*]] = sub i64 [[END]], [[START]]
; CHECK: loop:
; CHECK: %payload = phi
; CHECK: %slot = getelementptr inbounds ptr, ptr addrspace(1) %payload, i64 %i
; CHECK: [[ADDR:%.*]] = ptrtoint ptr addrspace(1) %slot to i64
; CHECK-NOT: @g_cjHeapRange
; CHECK: [[OFF:%.*]] = sub i64 [[ADDR]], [[START]]
; CHECK: icmp ult i64 [[OFF]], [[SIZE]]
; CHECK: @__cj_heap_range_scan_slow(i64 [[ADDR]])
; CHECK: load ptr addrspace(1), ptr addrspace(1) %slot
; CHECK: cj.loadbadmask = load
; CHECK: @CJ_MCC_LoadBarrierOnOopFieldPreloaded
; CHECK: @CJ_MCC_ReadRefField
; CHECK: @llvm.cj.gc.statepoint
; CHECK: %next = call {{.*}}@llvm.cj.gc.relocate
; CHECK: %remat = getelementptr ptr, ptr addrspace(1) %next, i64 1
define ptr addrspace(1) @walk(ptr addrspace(1) %base, i64 %n) gc "cangjie" {
entry:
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

; The owner is relocated and the payload is reconstructed in the header.
; CHECK-LABEL: define void @rematerialized(
; CHECK: [[BASE:%.*]] = load i64, ptr @g_cjHeapRangeStart
; CHECK: [[LIMIT:%.*]] = load i64, ptr @g_cjHeapRangeEnd
; CHECK: [[LEN:%.*]] = sub i64 [[LIMIT]], [[BASE]]
; CHECK: loop:
; CHECK: %payload = getelementptr ptr, ptr addrspace(1) %owner, i64 1
; CHECK: %slot = getelementptr inbounds ptr, ptr addrspace(1) %payload, i64 %i
; CHECK: [[P:%.*]] = ptrtoint ptr addrspace(1) %slot to i64
; CHECK: [[DELTA:%.*]] = sub i64 [[P]], [[BASE]]
; CHECK: icmp ult i64 [[DELTA]], [[LEN]]
; CHECK: @__cj_heap_range_scan_slow(i64 [[P]])
; CHECK: cj.loadbadmask = load
; CHECK: @llvm.cj.gc.statepoint
; CHECK: %next = call {{.*}}@llvm.cj.gc.relocate
define void @rematerialized(ptr addrspace(1) %base, i64 %n) gc "cangjie" {
entry:
  br label %loop
loop:
  %owner = phi ptr addrspace(1) [ %base, %entry ], [ %next, %loop ]
  %i = phi i64 [ 0, %entry ], [ %inc, %loop ]
  %payload = getelementptr ptr, ptr addrspace(1) %owner, i64 1
  %slot = getelementptr inbounds ptr, ptr addrspace(1) %payload, i64 %i
  %value = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %owner, ptr addrspace(1) %slot)
  %sp = call token (...) @llvm.cj.gc.statepoint(i64 1, i32 0, ptr elementtype(void ()) @poll, i32 0, i32 0) [ "gc-live"(ptr addrspace(1) %owner) ]
  %next = call ptr addrspace(1) @llvm.cj.gc.relocate.p1(token %sp, i32 0, i32 0)
  %inc = add i64 %i, 1
  %done = icmp eq i64 %inc, %n
  br i1 %done, label %exit, label %loop
exit:
  ret void
}

declare void @poll()
declare token @llvm.cj.gc.statepoint(...)
declare ptr addrspace(1) @llvm.cj.gc.relocate.p1(token, i32 immarg, i32 immarg)
declare ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1), ptr addrspace(1))
