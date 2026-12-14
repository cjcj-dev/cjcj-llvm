; RUN: llc --cangjie-pipeline -mtriple=x86_64-unknown-linux-gnu -cj-nonloop-barrier-threshold=16 -print-after=cj-barrier-lowering -o /dev/null < %s 2>&1 | FileCheck %s
; RUN: llc --cangjie-pipeline -mtriple=x86_64-unknown-linux-gnu -cj-nonloop-barrier-threshold=16 -print-module-scope -print-after=cj-barrier-lowering -o /dev/null < %s 2>&1 | FileCheck %s --check-prefix=HELPER

target triple = "x86_64-unknown-linux-gnu"

declare void @llvm.cj.gcwrite.ref(i8 addrspace(1)*, i8 addrspace(1)*, i8 addrspace(1)* addrspace(1)*, ...)
declare i8 addrspace(1)* @llvm.cj.atomic.load(i8 addrspace(1)*, i8 addrspace(1)* addrspace(1)*, i32)

; Pre-existing internal function colliding with the helper name must NOT be
; hijacked by CJBarrierLowering; the pass must create its own disambiguated
; helper (__cj_store_barrier_medium_slow.1) and call that instead.
define internal void @__cj_store_barrier_medium_slow(i64 %p, i8* %d) {
entry:
  ret void
}

; CHECK-LABEL: define void @store_ignores_user_named_helper(
; CHECK: call void @__cj_store_barrier_medium_slow.1(i64
; CHECK-NOT: call void @__cj_store_barrier_medium_slow(
define void @store_ignores_user_named_helper(i8 addrspace(1)* %base, i8 addrspace(1)* %val) gc "cangjie" {
entry:
  %f0 = getelementptr i8, i8 addrspace(1)* %base, i64 8
  %s0 = bitcast i8 addrspace(1)* %f0 to i8 addrspace(1)* addrspace(1)*
  call void (i8 addrspace(1)*, i8 addrspace(1)*, i8 addrspace(1)* addrspace(1)*, ...) @llvm.cj.gcwrite.ref(i8 addrspace(1)* %val, i8 addrspace(1)* %base, i8 addrspace(1)* addrspace(1)* %s0, i32 1)
  ret void
}

; 15 dynamic-order atomic loads (not fast-path eligible) + 1 strong store must
; NOT reach CJNonLoopBarrierThreshold=16; the strong store must keep storeFast.
; CHECK-LABEL: define void @dynamic_atomic_loads_do_not_demote_store(
; CHECK: storeFast:
; CHECK: call void @__cj_store_barrier_medium_slow.1(i64
define void @dynamic_atomic_loads_do_not_demote_store(i32 %ord, i8 addrspace(1)* %base, i8 addrspace(1)* %val) gc "cangjie" {
entry:
  %f0 = getelementptr i8, i8 addrspace(1)* %base, i64 8
  %s0 = bitcast i8 addrspace(1)* %f0 to i8 addrspace(1)* addrspace(1)*
  %a0 = call i8 addrspace(1)* @llvm.cj.atomic.load(i8 addrspace(1)* %base, i8 addrspace(1)* addrspace(1)* %s0, i32 %ord)
  %a1 = call i8 addrspace(1)* @llvm.cj.atomic.load(i8 addrspace(1)* %base, i8 addrspace(1)* addrspace(1)* %s0, i32 %ord)
  %a2 = call i8 addrspace(1)* @llvm.cj.atomic.load(i8 addrspace(1)* %base, i8 addrspace(1)* addrspace(1)* %s0, i32 %ord)
  %a3 = call i8 addrspace(1)* @llvm.cj.atomic.load(i8 addrspace(1)* %base, i8 addrspace(1)* addrspace(1)* %s0, i32 %ord)
  %a4 = call i8 addrspace(1)* @llvm.cj.atomic.load(i8 addrspace(1)* %base, i8 addrspace(1)* addrspace(1)* %s0, i32 %ord)
  %a5 = call i8 addrspace(1)* @llvm.cj.atomic.load(i8 addrspace(1)* %base, i8 addrspace(1)* addrspace(1)* %s0, i32 %ord)
  %a6 = call i8 addrspace(1)* @llvm.cj.atomic.load(i8 addrspace(1)* %base, i8 addrspace(1)* addrspace(1)* %s0, i32 %ord)
  %a7 = call i8 addrspace(1)* @llvm.cj.atomic.load(i8 addrspace(1)* %base, i8 addrspace(1)* addrspace(1)* %s0, i32 %ord)
  %a8 = call i8 addrspace(1)* @llvm.cj.atomic.load(i8 addrspace(1)* %base, i8 addrspace(1)* addrspace(1)* %s0, i32 %ord)
  %a9 = call i8 addrspace(1)* @llvm.cj.atomic.load(i8 addrspace(1)* %base, i8 addrspace(1)* addrspace(1)* %s0, i32 %ord)
  %a10 = call i8 addrspace(1)* @llvm.cj.atomic.load(i8 addrspace(1)* %base, i8 addrspace(1)* addrspace(1)* %s0, i32 %ord)
  %a11 = call i8 addrspace(1)* @llvm.cj.atomic.load(i8 addrspace(1)* %base, i8 addrspace(1)* addrspace(1)* %s0, i32 %ord)
  %a12 = call i8 addrspace(1)* @llvm.cj.atomic.load(i8 addrspace(1)* %base, i8 addrspace(1)* addrspace(1)* %s0, i32 %ord)
  %a13 = call i8 addrspace(1)* @llvm.cj.atomic.load(i8 addrspace(1)* %base, i8 addrspace(1)* addrspace(1)* %s0, i32 %ord)
  %a14 = call i8 addrspace(1)* @llvm.cj.atomic.load(i8 addrspace(1)* %base, i8 addrspace(1)* addrspace(1)* %s0, i32 %ord)
  call void (i8 addrspace(1)*, i8 addrspace(1)*, i8 addrspace(1)* addrspace(1)*, ...) @llvm.cj.gcwrite.ref(i8 addrspace(1)* %val, i8 addrspace(1)* %base, i8 addrspace(1)* addrspace(1)* %s0, i32 1)
  ret void
}

; HELPER-LABEL: define internal void @__cj_store_barrier_medium_slow.1(i64 %place, i8* %gcdata)
; HELPER: tail call void @CJ_MCC_StoreBarrierOnHeapField(
