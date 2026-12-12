; RUN: llc --cangjie-pipeline -verify-machineinstrs -print-after=cj-barrier-lowering -o /dev/null %s 2>&1 | FileCheck %s
; RUN: sed 's/getelementptr inbounds/getelementptr/' %s | llc --cangjie-pipeline -print-after=cj-barrier-lowering -o /dev/null 2>&1 | FileCheck %s --check-prefix=KEEP
; RUN: sed 's/; VARY //;s/ptr addrspace(1) %%p, i64 %i/ptr addrspace(1) %base, i64 %i/' %s | llc --cangjie-pipeline -print-after=cj-barrier-lowering -o /dev/null 2>&1 | FileCheck %s --check-prefix=KEEP
; RUN: sed 's/; REMAT //;s/ptr addrspace(1) %%p, i64 %i/ptr addrspace(1) %%payload, i64 %i/' %s | llc --cangjie-pipeline -verify-machineinstrs -print-after=cj-barrier-lowering -o /dev/null 2>&1 | FileCheck %s --check-prefix=REMAT

target triple = "x86_64-unknown-linux-gnu"

; A base at the reservation start could be one past a native object.
; On a miss, classify the actual slot, including entry zero. The owner
; may be unrelated to the allocation containing the slot.
; CHECK-LABEL: define ptr addrspace(1) @search(
; CHECK: [[BASE:%.*]] = freeze ptr addrspace(1) %p
; CHECK: [[ADDR:%.*]] = ptrtoint ptr addrspace(1) [[BASE]] to i64
; CHECK-DAG: icmp ugt i64 [[ADDR]],
; CHECK-DAG: icmp ult i64 [[ADDR]],
; CHECK: [[HIT:%.*]] = and i1
; CHECK: loop:
; CHECK: getelementptr inbounds ptr, ptr addrspace(1) [[BASE]], i64 %i
; CHECK: br i1 [[HIT]], label %loadFast, label %cj.read.inheap.check
; CHECK: cj.read.inheap.check:
; CHECK: load i64, ptr @g_cjHeapRangeStart
; CHECK: call {{.*}}@__cj_heap_range_scan_slow
; CHECK: loadFast:
; CHECK: load ptr addrspace(1), ptr addrspace(1) %slot
; CHECK: br i1 {{.*}}, label %gcNoMarked, label %gcMarked{{$}}
; CHECK: call {{.*}}@CJ_MCC_ReadRefField
; REMAT-LABEL: define ptr addrspace(1) @search(
; REMAT: %payload = getelementptr ptr, ptr addrspace(1) %p, i64 1
; REMAT: freeze ptr addrspace(1) %payload
; REMAT: loop:
; REMAT: br i1 %cj.loop.interior, label %loadFast, label %cj.read.inheap.check
; KEEP-LABEL: define ptr addrspace(1) @search(
; KEEP-NOT: @g_cjHeapRangeStart
; KEEP: loop:
; KEEP: load i64, ptr @g_cjHeapRangeStart
define ptr addrspace(1) @search(ptr addrspace(1) %p, ptr addrspace(1) %owner, i64 %n) gc "cangjie" {
entry:
  br label %loop

loop:
  %i = phi i64 [ 0, %entry ], [ %inc, %loop ]
  ; VARY %base = load ptr addrspace(1), ptr addrspace(1) %owner
  ; REMAT %payload = getelementptr ptr, ptr addrspace(1) %p, i64 1
  %slot = getelementptr inbounds ptr, ptr addrspace(1) %p, i64 %i
  %value = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %owner, ptr addrspace(1) %slot)
  %inc = add i64 %i, 1
  %done = icmp eq i64 %inc, %n
  br i1 %done, label %exit, label %loop

exit:
  ret ptr addrspace(1) %value
}

declare ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1), ptr addrspace(1))
