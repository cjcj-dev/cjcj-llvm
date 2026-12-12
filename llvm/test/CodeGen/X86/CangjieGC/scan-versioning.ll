; RUN: llc --cangjie-pipeline -verify-machineinstrs -print-after=cj-barrier-lowering -o /dev/null %s 2>&1 | FileCheck %s
; RUN: sed 's/getelementptr inbounds/getelementptr/' %s | llc --cangjie-pipeline -verify-machineinstrs -print-after=cj-barrier-lowering -o /dev/null 2>&1 | FileCheck %s --check-prefix=KEEP
; RUN: sed 's/; CALL //' %s | llc --cangjie-pipeline -verify-machineinstrs -print-after=cj-barrier-lowering -o /dev/null 2>&1 | FileCheck %s --check-prefix=KEEP

target triple = "x86_64-unknown-linux-gnu"

; The owner may be unrelated to the allocation. Strict interior membership
; of the frozen payload enables the heap loop. On a miss the accessor checks
; each slot, including native slots and slots in secondary reservations.
; CHECK-LABEL: define i64 @scan(
; CHECK: [[BASE:%.*]] = freeze ptr addrspace(1) %payload
; CHECK: [[ADDR:%.*]] = ptrtoint ptr addrspace(1) [[BASE]] to i64
; CHECK-DAG: icmp ugt i64 [[ADDR]],
; CHECK-DAG: icmp ult i64 [[ADDR]],
; CHECK: br i1 %cj.loop.interior, label %scan.heap, label %scan.heap.fallback
; CHECK: scan.heap:
; CHECK: %cj.loadbadmask.loop.init = load
; CHECK: loop:
; CHECK: %cj.loadbadmask.loop = phi
; CHECK: getelementptr inbounds ptr, ptr addrspace(1) [[BASE]], i64 %i
; CHECK-NOT: @g_cjHeapRange
; CHECK: load ptr addrspace(1), ptr addrspace(1) %slot
; CHECK: @CJ_MCC_LoadBarrierOnOopFieldPreloaded
; CHECK: %cj.loadbadmask.slow = load
; CHECK: lshr i64 {{.*}}, 16
; CHECK: exit:
; CHECK: phi i64 {{.*}}%loop.fallback{{.*}}%latch.fallback
; CHECK: loop.fallback:
; CHECK: %slot.fallback = getelementptr inbounds ptr, ptr addrspace(1) [[BASE]]
; CHECK-NOT: load ptr addrspace(1), ptr addrspace(1) %slot.fallback
; CHECK: @CJ_MCC_ReadRefField(ptr addrspace(1) %owner, ptr addrspace(1) %slot.fallback)
; KEEP-LABEL: define i64 @scan(
; KEEP-NOT: scan.heap
; KEEP: loop:
; KEEP: @CJ_MCC_ReadRefField
; KEEP-NOT: loop.fallback
define i64 @scan(ptr addrspace(1) %owner, ptr addrspace(1) %payload, i64 %n) gc "cangjie" {
entry:
  br label %loop
loop:
  %i = phi i64 [ 0, %entry ], [ %next, %latch ]
  %slot = getelementptr inbounds ptr, ptr addrspace(1) %payload, i64 %i
  %ref = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %owner, ptr addrspace(1) %slot)
  ; CALL call void @clobber()
  %found = icmp eq ptr addrspace(1) %ref, null
  br i1 %found, label %exit, label %latch
latch:
  %next = add i64 %i, 1
  %done = icmp eq i64 %next, %n
  br i1 %done, label %exit, label %loop
exit:
  ret i64 %i
}

declare void @clobber()
declare ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1), ptr addrspace(1))
