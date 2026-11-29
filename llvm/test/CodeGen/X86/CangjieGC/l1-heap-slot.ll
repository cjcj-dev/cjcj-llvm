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

@native_global = external addrspace(1) global i8 addrspace(1)*

; CHECK-LABEL: define i8 addrspace(1)* @read_stack(
; CHECK: @g_cjHeapRangeStart
; CHECK: @g_cjHeapRangeEnd
define i8 addrspace(1)* @read_stack(i8 addrspace(1)* %base) gc "cangjie" {
entry:
  %p = alloca i8 addrspace(1)*
  %slot = addrspacecast i8 addrspace(1)** %p to i8 addrspace(1)* addrspace(1)*
  %r = call i8 addrspace(1)* @llvm.cj.gcread.ref(i8 addrspace(1)* %base, i8 addrspace(1)* addrspace(1)* %slot), !cj.heap.slot !0
  ret i8 addrspace(1)* %r
}

; CHECK-LABEL: define i8 addrspace(1)* @read_native(
; CHECK: @g_cjHeapRangeStart
; CHECK: @g_cjHeapRangeEnd
define i8 addrspace(1)* @read_native(i8 addrspace(1)* %base, i8 addrspace(1)** %p) gc "cangjie" {
entry:
  %slot = addrspacecast i8 addrspace(1)** %p to i8 addrspace(1)* addrspace(1)*
  %r = call i8 addrspace(1)* @llvm.cj.gcread.ref(i8 addrspace(1)* %base, i8 addrspace(1)* addrspace(1)* %slot), !cj.heap.slot !0
  ret i8 addrspace(1)* %r
}

; CHECK-LABEL: define i8 addrspace(1)* @read_global(
; CHECK: @g_cjHeapRangeStart
; CHECK: @g_cjHeapRangeEnd
define i8 addrspace(1)* @read_global(i8 addrspace(1)* %base) gc "cangjie" {
entry:
  %r = call i8 addrspace(1)* @llvm.cj.gcread.ref(i8 addrspace(1)* %base, i8 addrspace(1)* addrspace(1)* @native_global), !cj.heap.slot !0
  ret i8 addrspace(1)* %r
}

; CHECK-LABEL: define i8 addrspace(1)* @read_bits(
; CHECK: @g_cjHeapRangeStart
; CHECK: @g_cjHeapRangeEnd
define i8 addrspace(1)* @read_bits(i8 addrspace(1)* %base, i64 %address) gc "cangjie" {
entry:
  %slot = inttoptr i64 %address to i8 addrspace(1)* addrspace(1)*
  %r = call i8 addrspace(1)* @llvm.cj.gcread.ref(i8 addrspace(1)* %base, i8 addrspace(1)* addrspace(1)* %slot), !cj.heap.slot !0
  ret i8 addrspace(1)* %r
}

; CHECK-LABEL: define i8 addrspace(1)* @read_phi(
; CHECK: @g_cjHeapRangeStart
; CHECK: @g_cjHeapRangeEnd
define i8 addrspace(1)* @read_phi(i8 addrspace(1)* %base, i1 %c, i8 addrspace(1)* addrspace(1)* %heap, i8 addrspace(1)** %p) gc "cangjie" {
entry:
  %stack = addrspacecast i8 addrspace(1)** %p to i8 addrspace(1)* addrspace(1)*
  br i1 %c, label %left, label %right
left:
  br label %join
right:
  br label %join
join:
  %slot = phi i8 addrspace(1)* addrspace(1)* [ %heap, %left ], [ %stack, %right ]
  %r = call i8 addrspace(1)* @llvm.cj.gcread.ref(i8 addrspace(1)* %base, i8 addrspace(1)* addrspace(1)* %slot), !cj.heap.slot !0
  ret i8 addrspace(1)* %r
}

; CHECK-LABEL: define i8 addrspace(1)* @read_select(
; CHECK: @g_cjHeapRangeStart
; CHECK: @g_cjHeapRangeEnd
define i8 addrspace(1)* @read_select(i8 addrspace(1)* %base, i1 %c, i8 addrspace(1)* addrspace(1)* %heap, i8 addrspace(1)** %p) gc "cangjie" {
entry:
  %stack = addrspacecast i8 addrspace(1)** %p to i8 addrspace(1)* addrspace(1)*
  %slot = select i1 %c, i8 addrspace(1)* addrspace(1)* %heap, i8 addrspace(1)* addrspace(1)* %stack
  %r = call i8 addrspace(1)* @llvm.cj.gcread.ref(i8 addrspace(1)* %base, i8 addrspace(1)* addrspace(1)* %slot), !cj.heap.slot !0
  ret i8 addrspace(1)* %r
}

; CHECK-LABEL: define i8 addrspace(1)* @read_loop(
; CHECK-NOT: @g_cjHeapRangeStart
; CHECK: cj.loadbadmask
define i8 addrspace(1)* @read_loop(i8 addrspace(1)* %base, i1 %again, i8 addrspace(1)* addrspace(1)* %heap) gc "cangjie" {
entry:
  br label %loop
loop:
  %slot = phi i8 addrspace(1)* addrspace(1)* [ %heap, %entry ], [ %next, %loop ]
  %next = getelementptr i8 addrspace(1)*, i8 addrspace(1)* addrspace(1)* %slot, i64 1
  br i1 %again, label %loop, label %done
done:
  %r = call i8 addrspace(1)* @llvm.cj.gcread.ref(i8 addrspace(1)* %base, i8 addrspace(1)* addrspace(1)* %slot), !cj.heap.slot !0
  ret i8 addrspace(1)* %r
}

; A possibly native arm must not discharge a null-owner write as plain storage.
; CHECK-LABEL: define void @write_mixed(
; CHECK: @g_cjHeapRangeStart
; CHECK: storeAccessor:
; CHECK: @CJ_MCC_Write
; CHECK: @CJ_MCC_StoreBarrierOnHeapField(
define void @write_mixed(i1 %c, i8 addrspace(1)* %value, i8 addrspace(1)* addrspace(1)* %heap, i8 addrspace(1)** %p) gc "cangjie" {
  %stack = addrspacecast i8 addrspace(1)** %p to i8 addrspace(1)* addrspace(1)*
  %slot = select i1 %c, i8 addrspace(1)* addrspace(1)* %heap, i8 addrspace(1)* addrspace(1)* %stack
  call void (i8 addrspace(1)*, i8 addrspace(1)*, i8 addrspace(1)* addrspace(1)*, ...) @llvm.cj.gcwrite.ref(i8 addrspace(1)* %value, i8 addrspace(1)* null, i8 addrspace(1)* addrspace(1)* %slot, i32 1), !cj.heap.slot !0
  ret void
}

; A class field read can itself produce the next field's owner. Its lowered
; uncolor operation uses inttoptr; the original owner is still a managed ref.
; CHECK-LABEL: define i8 addrspace(1)* @read_chain(
; CHECK-NOT: @g_cjHeapRangeStart
; CHECK: ret i8 addrspace(1)*
define i8 addrspace(1)* @read_chain(i8 addrspace(1)* %base, i8 addrspace(1)* addrspace(1)* %slot) gc "cangjie" {
  %owner = call i8 addrspace(1)* @llvm.cj.gcread.ref(i8 addrspace(1)* %base, i8 addrspace(1)* addrspace(1)* %slot), !cj.heap.slot !0
  %field = bitcast i8 addrspace(1)* %owner to i8 addrspace(1)* addrspace(1)*
  %r = call i8 addrspace(1)* @llvm.cj.gcread.ref(i8 addrspace(1)* %owner, i8 addrspace(1)* addrspace(1)* %field), !cj.heap.slot !0
  ret i8 addrspace(1)* %r
}

declare i8 addrspace(1)* @llvm.cj.gcread.ref(i8 addrspace(1)*, i8 addrspace(1)* addrspace(1)*)
declare void @llvm.cj.gcwrite.ref(i8 addrspace(1)*, i8 addrspace(1)*, i8 addrspace(1)* addrspace(1)*, ...)
!0 = !{}
!1 = !{i32 1}
