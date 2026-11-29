; RUN: llc --cangjie-pipeline -print-after=cj-barrier-lowering -verify-machineinstrs -o /dev/null %s 2>&1 | FileCheck %s
target triple = "x86_64-unknown-linux-gnu"

; CHECK-LABEL: define i8 addrspace(1)* @read_heap(
; CHECK-NOT: @g_cjHeapRangeStart
; CHECK-NOT: @g_cjHeapRangeEnd
; CHECK: cj.loadbadmask
; CHECK: @CJ_MCC_LoadBarrierOnOopFieldPreloaded
define i8 addrspace(1)* @read_heap(i8 addrspace(1)* %base, i8 addrspace(1)* addrspace(1)* %slot) gc "cangjie" {
  %r = call i8 addrspace(1)* @llvm.cj.gcread.ref(i8 addrspace(1)* %base, i8 addrspace(1)* addrspace(1)* %slot), !cj.heap.slot !0
  ret i8 addrspace(1)* %r
}

; CHECK-LABEL: define i8 addrspace(1)* @read_unknown(
; CHECK: @g_cjHeapRangeStart
; CHECK: @g_cjHeapRangeEnd
; CHECK: cj.loadbadmask
; CHECK: @CJ_MCC_LoadBarrierOnOopFieldPreloaded
define i8 addrspace(1)* @read_unknown(i8 addrspace(1)* %base, i8 addrspace(1)* addrspace(1)* %slot) gc "cangjie" {
  %r = call i8 addrspace(1)* @llvm.cj.gcread.ref(i8 addrspace(1)* %base, i8 addrspace(1)* addrspace(1)* %slot)
  ret i8 addrspace(1)* %r
}

; CHECK-LABEL: define i8 addrspace(1)* @read_malformed(
; CHECK: @g_cjHeapRangeStart
; CHECK: @g_cjHeapRangeEnd
; CHECK: cj.loadbadmask
; CHECK: @CJ_MCC_LoadBarrierOnOopFieldPreloaded
define i8 addrspace(1)* @read_malformed(i8 addrspace(1)* %base, i8 addrspace(1)* addrspace(1)* %slot) gc "cangjie" {
  %r = call i8 addrspace(1)* @llvm.cj.gcread.ref(i8 addrspace(1)* %base, i8 addrspace(1)* addrspace(1)* %slot), !cj.heap.slot !1
  ret i8 addrspace(1)* %r
}

; CHECK-LABEL: define void @write_heap(
; CHECK-NOT: @g_cjHeapRangeStart
; CHECK-NOT: @g_cjHeapRangeEnd
; CHECK: cj.storebadmask
; CHECK: @CJ_MCC_StoreBarrierOnHeapField(
; CHECK: store atomic i64
define void @write_heap(i8 addrspace(1)* %base, i8 addrspace(1)* addrspace(1)* %slot) gc "cangjie" {
  call void (i8 addrspace(1)*, i8 addrspace(1)*, i8 addrspace(1)* addrspace(1)*, ...) @llvm.cj.gcwrite.ref(i8 addrspace(1)* %base, i8 addrspace(1)* %base, i8 addrspace(1)* addrspace(1)* %slot, i32 1), !cj.heap.slot !0
  ret void
}

; CHECK-LABEL: define void @write_unknown(
; CHECK: @g_cjHeapRangeStart
; CHECK: @g_cjHeapRangeEnd
; CHECK: cj.storebadmask
; CHECK: @CJ_MCC_StoreBarrierOnHeapField(
; CHECK: store atomic i64
define void @write_unknown(i8 addrspace(1)* %base, i8 addrspace(1)* addrspace(1)* %slot) gc "cangjie" {
  call void (i8 addrspace(1)*, i8 addrspace(1)*, i8 addrspace(1)* addrspace(1)*, ...) @llvm.cj.gcwrite.ref(i8 addrspace(1)* %base, i8 addrspace(1)* %base, i8 addrspace(1)* addrspace(1)* %slot, i32 1)
  ret void
}

; CHECK-LABEL: define void @write_malformed(
; CHECK: @g_cjHeapRangeStart
; CHECK: @g_cjHeapRangeEnd
; CHECK: cj.storebadmask
; CHECK: @CJ_MCC_StoreBarrierOnHeapField(
; CHECK: store atomic i64
define void @write_malformed(i8 addrspace(1)* %base, i8 addrspace(1)* addrspace(1)* %slot) gc "cangjie" {
  call void (i8 addrspace(1)*, i8 addrspace(1)*, i8 addrspace(1)* addrspace(1)*, ...) @llvm.cj.gcwrite.ref(i8 addrspace(1)* %base, i8 addrspace(1)* %base, i8 addrspace(1)* addrspace(1)* %slot, i32 1), !cj.heap.slot !1
  ret void
}

declare i8 addrspace(1)* @llvm.cj.gcread.ref(i8 addrspace(1)*, i8 addrspace(1)* addrspace(1)*)
declare void @llvm.cj.gcwrite.ref(i8 addrspace(1)*, i8 addrspace(1)*, i8 addrspace(1)* addrspace(1)*, ...)
!0 = !{}
!1 = !{i32 1}
