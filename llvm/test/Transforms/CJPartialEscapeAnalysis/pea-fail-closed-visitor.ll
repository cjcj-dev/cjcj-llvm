; RUN: opt -opaque-pointers -passes='cgscc(cj-pea),verify' -S %s | FileCheck %s --check-prefixes=CHECK,PEA
; RUN: opt -opaque-pointers -passes='cgscc(cj-pea),verify' -cj-disable-partial-ea -S %s | FileCheck %s --check-prefixes=CHECK,DEPTH

; The partial escape analysis must fail closed: an instruction it has no
; dedicated rule for escapes every managed pointer it consumes. An object
; whose address becomes an integer, or that is published through an atomic,
; freeze or aggregate, stays on the heap, as does one whose address is stored
; or returned after an addrspacecast out of the GC address space. GEPs,
; pointer casts, control flow and the uncolour peel
; inttoptr(and(ptrtoint P, mask)) remain transparent.

target datalayout = "e-p:64:64-p1:64:64-i64:64"
target triple = "x86_64-unknown-linux-gnu"

%TypeInfo = type { i8 }
%Holder = type { i64 }

@holder.ti = external global %TypeInfo, !RelatedType !0
@slot = global ptr addrspace(1) null
@addr.slot = global i64 0

declare ptr addrspace(1) @CJ_MCC_NewObject(ptr, i32)

; A loop allocation is hoisted to a single alloca, so integer addresses from
; different iterations would compare equal.
; CHECK-LABEL: define i1 @ptrtoint_eq_prev_in_loop(
; CHECK-NOT: alloca { ptr, %Holder }
; CHECK: %obj = call ptr addrspace(1) @CJ_MCC_NewObject(
; CHECK: %addr = ptrtoint ptr addrspace(1) %obj to i64
; CHECK: %same = icmp eq i64 %addr, %prev
define i1 @ptrtoint_eq_prev_in_loop(i64 %n) gc "cangjie" {
entry:
  br label %loop
loop:
  %i = phi i64 [ 0, %entry ], [ %inext, %loop ]
  %prev = phi i64 [ 0, %entry ], [ %addr, %loop ]
  %anysame = phi i1 [ false, %entry ], [ %acc, %loop ]
  %obj = call ptr addrspace(1) @CJ_MCC_NewObject(ptr @holder.ti, i32 16)
  %field = getelementptr inbounds i8, ptr addrspace(1) %obj, i64 8
  store i64 %i, ptr addrspace(1) %field, align 8
  %addr = ptrtoint ptr addrspace(1) %obj to i64
  %same = icmp eq i64 %addr, %prev
  %acc = or i1 %anysame, %same
  %inext = add i64 %i, 1
  %done = icmp eq i64 %inext, %n
  br i1 %done, label %exit, label %loop
exit:
  ret i1 %acc
}

; An integer address stored to memory is not tracked.
; CHECK-LABEL: define void @ptrtoint_store(
; CHECK-NOT: alloca { ptr, %Holder }
; CHECK: %obj = call ptr addrspace(1) @CJ_MCC_NewObject(
define void @ptrtoint_store() gc "cangjie" {
entry:
  %obj = call ptr addrspace(1) @CJ_MCC_NewObject(ptr @holder.ti, i32 16)
  %field = getelementptr inbounds i8, ptr addrspace(1) %obj, i64 8
  store i64 1, ptr addrspace(1) %field, align 8
  %addr = ptrtoint ptr addrspace(1) %obj to i64
  store i64 %addr, ptr @addr.slot, align 8
  ret void
}

; CHECK-LABEL: define void @atomicrmw_publish(
; CHECK-NOT: alloca { ptr, %Holder }
; CHECK: %obj = call ptr addrspace(1) @CJ_MCC_NewObject(
define void @atomicrmw_publish() gc "cangjie" {
entry:
  %obj = call ptr addrspace(1) @CJ_MCC_NewObject(ptr @holder.ti, i32 16)
  %field = getelementptr inbounds i8, ptr addrspace(1) %obj, i64 8
  store i64 1, ptr addrspace(1) %field, align 8
  %old = atomicrmw xchg ptr @slot, ptr addrspace(1) %obj seq_cst
  ret void
}

; CHECK-LABEL: define void @cmpxchg_publish(
; CHECK-NOT: alloca { ptr, %Holder }
; CHECK: %obj = call ptr addrspace(1) @CJ_MCC_NewObject(
define void @cmpxchg_publish() gc "cangjie" {
entry:
  %obj = call ptr addrspace(1) @CJ_MCC_NewObject(ptr @holder.ti, i32 16)
  %field = getelementptr inbounds i8, ptr addrspace(1) %obj, i64 8
  store i64 1, ptr addrspace(1) %field, align 8
  %pair = cmpxchg ptr @slot, ptr addrspace(1) null, ptr addrspace(1) %obj seq_cst seq_cst
  ret void
}

; CHECK-LABEL: define void @freeze_publish(
; CHECK-NOT: alloca { ptr, %Holder }
; CHECK: %obj = call ptr addrspace(1) @CJ_MCC_NewObject(
define void @freeze_publish() gc "cangjie" {
entry:
  %obj = call ptr addrspace(1) @CJ_MCC_NewObject(ptr @holder.ti, i32 16)
  %field = getelementptr inbounds i8, ptr addrspace(1) %obj, i64 8
  store i64 1, ptr addrspace(1) %field, align 8
  %frozen = freeze ptr addrspace(1) %obj
  store ptr addrspace(1) %frozen, ptr @slot, align 8
  ret void
}

; CHECK-LABEL: define void @insertvalue_publish(
; CHECK-NOT: alloca { ptr, %Holder }
; CHECK: %obj = call ptr addrspace(1) @CJ_MCC_NewObject(
define void @insertvalue_publish() gc "cangjie" {
entry:
  %obj = call ptr addrspace(1) @CJ_MCC_NewObject(ptr @holder.ti, i32 16)
  %field = getelementptr inbounds i8, ptr addrspace(1) %obj, i64 8
  store i64 1, ptr addrspace(1) %field, align 8
  %agg = insertvalue { ptr addrspace(1), i64 } undef, ptr addrspace(1) %obj, 0
  store { ptr addrspace(1), i64 } %agg, ptr @slot, align 8
  ret void
}

; A native pointer into the object is captured by being stored or returned.
; CHECK-LABEL: define void @addrspacecast_store(
; CHECK-NOT: alloca { ptr, %Holder }
; CHECK: %obj = call ptr addrspace(1) @CJ_MCC_NewObject(
define void @addrspacecast_store() gc "cangjie" {
entry:
  %obj = call ptr addrspace(1) @CJ_MCC_NewObject(ptr @holder.ti, i32 16)
  %field = getelementptr inbounds i8, ptr addrspace(1) %obj, i64 8
  store i64 1, ptr addrspace(1) %field, align 8
  %native = addrspacecast ptr addrspace(1) %obj to ptr
  store ptr %native, ptr @slot, align 8
  ret void
}

; CHECK-LABEL: define void @addrspacecast_field_store(
; CHECK-NOT: alloca { ptr, %Holder }
; CHECK: %obj = call ptr addrspace(1) @CJ_MCC_NewObject(
define void @addrspacecast_field_store() gc "cangjie" {
entry:
  %obj = call ptr addrspace(1) @CJ_MCC_NewObject(ptr @holder.ti, i32 16)
  %field = getelementptr inbounds i8, ptr addrspace(1) %obj, i64 8
  store i64 1, ptr addrspace(1) %field, align 8
  %native = addrspacecast ptr addrspace(1) %field to ptr
  store ptr %native, ptr @slot, align 8
  ret void
}

; CHECK-LABEL: define ptr @addrspacecast_return(
; CHECK-NOT: alloca { ptr, %Holder }
; CHECK: %obj = call ptr addrspace(1) @CJ_MCC_NewObject(
define ptr @addrspacecast_return() gc "cangjie" {
entry:
  %obj = call ptr addrspace(1) @CJ_MCC_NewObject(ptr @holder.ti, i32 16)
  %field = getelementptr inbounds i8, ptr addrspace(1) %obj, i64 8
  store i64 1, ptr addrspace(1) %field, align 8
  %native = addrspacecast ptr addrspace(1) %obj to ptr
  ret ptr %native
}

; Accessing the object through a native pointer is not a capture.
; CHECK-LABEL: define i64 @addrspacecast_local(
; CHECK: alloca { ptr, %Holder }
; CHECK-NOT: call ptr addrspace(1) @CJ_MCC_NewObject(
; CHECK: ret i64
define i64 @addrspacecast_local() gc "cangjie" {
entry:
  %obj = call ptr addrspace(1) @CJ_MCC_NewObject(ptr @holder.ti, i32 16)
  %native = addrspacecast ptr addrspace(1) %obj to ptr
  %field = getelementptr inbounds i8, ptr %native, i64 8
  store i64 1, ptr %field, align 8
  %v = load i64, ptr %field, align 8
  ret i64 %v
}

; Control flow, GEPs and field accesses in a loop do not escape the object.
; CHECK-LABEL: define i64 @local_in_loop(
; CHECK: alloca { ptr, %Holder }
; CHECK-NOT: call ptr addrspace(1) @CJ_MCC_NewObject(
; CHECK: ret i64
define i64 @local_in_loop(i64 %n) gc "cangjie" {
entry:
  br label %loop
loop:
  %i = phi i64 [ 0, %entry ], [ %inext, %latch ]
  %sum = phi i64 [ 0, %entry ], [ %sumnext, %latch ]
  %obj = call ptr addrspace(1) @CJ_MCC_NewObject(ptr @holder.ti, i32 16)
  %field = getelementptr inbounds i8, ptr addrspace(1) %obj, i64 8
  store i64 %i, ptr addrspace(1) %field, align 8
  %v = load i64, ptr addrspace(1) %field, align 8
  %sel = and i64 %v, 1
  switch i64 %sel, label %latch [
    i64 0, label %even
  ]
even:
  br label %latch
latch:
  %add = phi i64 [ %v, %loop ], [ 0, %even ]
  %sumnext = add i64 %sum, %add
  %inext = add i64 %i, 1
  %done = icmp eq i64 %inext, %n
  br i1 %done, label %exit, label %loop
exit:
  ret i64 %sumnext
}

; The uncolour peel yields the same object, so the partial analysis still
; promotes it (EADepthImpl treats every ptrtoint as an escape).
; CHECK-LABEL: define i64 @uncolour_peel(
; PEA: alloca { ptr, %Holder }
; PEA-NOT: call ptr addrspace(1) @CJ_MCC_NewObject(
; DEPTH-NOT: alloca { ptr, %Holder }
; DEPTH: %obj = call ptr addrspace(1) @CJ_MCC_NewObject(
; CHECK: ret i64
define i64 @uncolour_peel() gc "cangjie" {
entry:
  %obj = call ptr addrspace(1) @CJ_MCC_NewObject(ptr @holder.ti, i32 16)
  %int = ptrtoint ptr addrspace(1) %obj to i64
  %masked = and i64 %int, 281474976710655
  %peeled = inttoptr i64 %masked to ptr addrspace(1)
  %field = getelementptr inbounds i8, ptr addrspace(1) %peeled, i64 8
  store i64 7, ptr addrspace(1) %field, align 8
  %v = load i64, ptr addrspace(1) %field, align 8
  ret i64 %v
}

!0 = !{%Holder undef}
