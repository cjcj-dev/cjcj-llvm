; RUN: llc --cangjie-pipeline -verify-machineinstrs -print-after=cj-barrier-lowering -o /dev/null %s 2>&1 | FileCheck %s
; RUN: sed 's/; WRITE //; /%result = call/d; s/ret ptr addrspace(1) %result/ret ptr addrspace(1) %b.next/' %s | llc --cangjie-pipeline -verify-machineinstrs -print-after=cj-barrier-lowering -o /dev/null 2>&1 | FileCheck %s --check-prefix=STORE

target triple = "x86_64-unknown-linux-gnu"

; The two arguments may alias. Share only the startup reservation data.
; Reclassify each actual slot, reloading the mask and the colored value
; after the statepoint. A miss still scans the other reservations.
; CHECK-LABEL: define ptr addrspace(1) @fields(
; CHECK: [[START:%.*]] = load i64, ptr @g_cjHeapRangeStart
; CHECK: [[END:%.*]] = load i64, ptr @g_cjHeapRangeEnd
; CHECK: [[SIZE:%.*]] = sub i64 [[END]], [[START]]
; CHECK: loop:
; CHECK-NOT: @g_cjHeapRange
; CHECK: [[X:%.*]] = ptrtoint ptr addrspace(1) %x to i64
; CHECK: [[DX:%.*]] = sub i64 [[X]], [[START]]
; CHECK: icmp ult i64 [[DX]], [[SIZE]]
; CHECK: @__cj_heap_range_scan_slow
; CHECK: load ptr addrspace(1), ptr addrspace(1) %x
; CHECK: cj.loadbadmask = load
; CHECK: @llvm.cj.gc.statepoint
; CHECK: %b.next = call {{.*}}@llvm.cj.gc.relocate
; CHECK: %y = getelementptr i8, ptr addrspace(1) %b.next, i64 16
; CHECK: [[Y:%.*]] = ptrtoint ptr addrspace(1) %y to i64
; CHECK: [[DY:%.*]] = sub i64 [[Y]], [[START]]
; CHECK: icmp ult i64 [[DY]], [[SIZE]]
; CHECK: @__cj_heap_range_scan_slow
; CHECK: load ptr addrspace(1), ptr addrspace(1) %y
; CHECK: cj.loadbadmask{{[0-9]+}} = load
; CHECK: @CJ_MCC_ReadRefField
; STORE-LABEL: define ptr addrspace(1) @fields(
; STORE: [[SIZE:%.*]] = sub i64
; STORE: loop:
; STORE: @llvm.cj.gc.statepoint
; STORE: %b.next = call {{.*}}@llvm.cj.gc.relocate
; STORE: %y = getelementptr i8, ptr addrspace(1) %b.next, i64 16
; STORE: icmp ult i64 {{.*}}, [[SIZE]]
; STORE: @__cj_heap_range_scan_slow
; STORE: cj.storebadmask = load
; STORE: @CJ_MCC_StoreBarrierOnHeapField
; STORE: cj.storegoodmask{{[0-9]*}} = load
define ptr addrspace(1) @fields(ptr addrspace(1) %a, ptr addrspace(1) %b, i1 %repeat) gc "cangjie" {
entry:
  br label %loop

loop:
  %p = phi ptr addrspace(1) [ %a, %entry ], [ %a.next, %loop ]
  %q = phi ptr addrspace(1) [ %b, %entry ], [ %b.next, %loop ]
  %x = getelementptr i8, ptr addrspace(1) %p, i64 8
  %v = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %p, ptr addrspace(1) %x)
  %sp = call token (...) @llvm.cj.gc.statepoint(i64 1, i32 0, ptr elementtype(void (ptr addrspace(1))) @mutate, i32 1, i32 0, ptr addrspace(1) %v) [ "gc-live"(ptr addrspace(1) %p, ptr addrspace(1) %q) ]
  %a.next = call ptr addrspace(1) @llvm.cj.gc.relocate.p1(token %sp, i32 0, i32 0)
  %b.next = call ptr addrspace(1) @llvm.cj.gc.relocate.p1(token %sp, i32 1, i32 1)
  %y = getelementptr i8, ptr addrspace(1) %b.next, i64 16
  %result = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %b.next, ptr addrspace(1) %y)
  ; WRITE call void (ptr addrspace(1), ptr addrspace(1), ptr addrspace(1), ...) @llvm.cj.gcwrite.ref(ptr addrspace(1) null, ptr addrspace(1) %b.next, ptr addrspace(1) %y, i32 1)
  br i1 %repeat, label %loop, label %exit

exit:
  ret ptr addrspace(1) %result
}

declare token @llvm.cj.gc.statepoint(...)
declare ptr addrspace(1) @llvm.cj.gc.relocate.p1(token, i32 immarg, i32 immarg)
declare ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1), ptr addrspace(1))
declare void @llvm.cj.gcwrite.ref(ptr addrspace(1), ptr addrspace(1), ptr addrspace(1), ...)
declare void @mutate(ptr addrspace(1))
