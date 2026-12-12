; RUN: opt -passes='cj-rewrite-statepoint<O2>' %s | llc --cangjie-pipeline -verify-machineinstrs -print-after=cj-barrier-lowering -o /dev/null 2>&1 | FileCheck %s

target triple = "x86_64-unknown-linux-gnu"

; The reservation bounds survive the call. Each read still classifies its
; own slot and the first read after the call needs a fresh load mask.
; CHECK-LABEL: define ptr addrspace(1) @chain(
; CHECK: reads:
; CHECK: [[START:%.*]] = load i64, ptr @g_cjHeapRangeStart
; CHECK: [[END:%.*]] = load i64, ptr @g_cjHeapRangeEnd
; CHECK: [[SIZE:%.*]] = sub i64 [[END]], [[START]]
; CHECK: icmp ult i64 {{.*}}, [[SIZE]]
; CHECK: @__cj_heap_range_scan_slow
; CHECK: @CJ_MCC_LoadBarrierOnOopFieldPreloaded
; CHECK: @llvm.cj.gc.statepoint
; CHECK: [[R:%.*]] = call {{.*}}@llvm.cj.gc.relocate
; CHECK: [[ADDR:%.*]] = ptrtoint ptr addrspace(1) [[R]] to i64
; CHECK: [[OFF:%.*]] = sub i64 [[ADDR]], [[START]]
; CHECK: icmp ult i64 [[OFF]], [[SIZE]]
; CHECK: @__cj_heap_range_scan_slow(i64 [[ADDR]])
; CHECK: cj.loadbadmask{{.*}} = load
; CHECK: @CJ_MCC_LoadBarrierOnOopFieldPreloaded
; CHECK: icmp ult i64 {{.*}}, [[SIZE]]
; CHECK: @__cj_heap_range_scan_slow
; CHECK: @CJ_MCC_LoadBarrierOnOopFieldPreloaded
; CHECK: bypass:
; CHECK: load i64, ptr @g_cjHeapRangeStart
; CHECK: load i64, ptr @g_cjHeapRangeEnd
; CHECK: @__cj_heap_range_scan_slow
define ptr addrspace(1) @chain(ptr addrspace(1) %a, ptr addrspace(1) %b, i1 %cond) gc "cangjie" {
entry:
  br i1 %cond, label %reads, label %bypass
reads:
  %x = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %a, ptr addrspace(1) %a)
  call void @poll()
  %y = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %x, ptr addrspace(1) %x)
  %z = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %y, ptr addrspace(1) %y)
  ret ptr addrspace(1) %z
bypass:
  %other = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %b, ptr addrspace(1) %b)
  ret ptr addrspace(1) %other
}

declare void @poll()
declare ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1), ptr addrspace(1))
