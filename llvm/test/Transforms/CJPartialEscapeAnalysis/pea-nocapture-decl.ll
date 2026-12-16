; RUN: opt -opaque-pointers -passes='cgscc(cj-pea),verify' -S %s | FileCheck %s --check-prefixes=PROMOTE,HEAP
; RUN: opt -opaque-pointers -passes='cgscc(cj-pea),verify' -cj-disable-partial-ea -S %s | FileCheck %s --check-prefixes=PROMOTE,HEAP
; RUN: opt -opaque-pointers -passes='cgscc(cj-pea),cj-rewrite-statepoint,function(verify<safepoint-ir>),verify' -S %s | FileCheck %s --check-prefix=ROOTS

target datalayout = "e-p:64:64-p1:64:64-i64:64"
target triple = "x86_64-unknown-linux-gnu"

%TypeInfo = type { i8 }
%Cell = type { i64 }
%Holder = type { ptr addrspace(1) }
%ArrayBase = type { i64 }
%ArrayLayout = type { %ArrayBase, [0 x ptr addrspace(1)] }

@cell.ti = external global %TypeInfo, !RelatedType !0
@holder.ti = external global %TypeInfo, !RelatedType !1
@array.ti = external global %TypeInfo, !RelatedType !2
@heap.ref = global ptr addrspace(1) null

declare ptr addrspace(1) @CJ_MCC_NewObject(ptr, i32)
declare ptr addrspace(1) @CJ_MCC_NewArray(ptr, i64)
declare void @llvm.cj.gcwrite.ref(ptr addrspace(1), ptr addrspace(1), ptr addrspace(1), ...)
declare void @llvm.cj.gcwrite.static.ref(ptr addrspace(1), ptr)

declare void @borrow(ptr addrspace(1) nocapture)
declare void @capture(ptr addrspace(1))
declare ptr addrspace(1) @identity(ptr addrspace(1) nocapture returned)
declare ptr addrspace(1) @read_field(ptr addrspace(1) nocapture) readonly
declare void @capture_alias(ptr addrspace(1) nocapture, ptr addrspace(1))
declare void @ignore(ptr addrspace(1)) readnone
declare void @overwrite(ptr addrspace(1) nocapture writeonly)

define void @promote_object(ptr addrspace(1) %value) gc "cangjie" {
; PROMOTE-LABEL: define void @promote_object(
; PROMOTE: [[OBJECT:%.*]] = alloca { ptr, %Holder }, align 8, !ea_val
; PROMOTE-NOT: @CJ_MCC_NewObject(
; PROMOTE: store ptr @holder.ti, ptr [[OBJECT]]
; PROMOTE: [[ARG:%.*]] = addrspacecast ptr [[OBJECT]] to ptr addrspace(1)
; PROMOTE: call void @borrow(ptr addrspace(1) [[ARG]])
; ROOTS-LABEL: define void @promote_object(
; ROOTS: [[OBJECT:%.*]] = alloca { ptr, %Holder }
; ROOTS: @llvm.cj.gc.statepoint({{.*}}@borrow, {{.*}}[ "struct-live"(ptr [[OBJECT]]) ]
  %object = call ptr addrspace(1) @CJ_MCC_NewObject(ptr @holder.ti, i32 16)
  %field = getelementptr inbounds i8, ptr addrspace(1) %object, i64 8
  call void (ptr addrspace(1), ptr addrspace(1), ptr addrspace(1), ...) @llvm.cj.gcwrite.ref(ptr addrspace(1) %value, ptr addrspace(1) %object, ptr addrspace(1) %field)
  call void @borrow(ptr addrspace(1) %object)
  ret void
}

define void @promote_array(ptr addrspace(1) %value) gc "cangjie" {
; PROMOTE-LABEL: define void @promote_array(
; PROMOTE: [[ARRAY:%.*]] = alloca { ptr, { %ArrayBase, [2 x ptr addrspace(1)] } }, align 8, !ea_val
; PROMOTE-NOT: @CJ_MCC_NewArray(
; PROMOTE: store i64 2, ptr
; PROMOTE: store ptr @array.ti, ptr [[ARRAY]]
; PROMOTE: [[ARG:%.*]] = addrspacecast ptr [[ARRAY]] to ptr addrspace(1)
; PROMOTE: call void @borrow(ptr addrspace(1) [[ARG]])
; ROOTS-LABEL: define void @promote_array(
; ROOTS: [[ARRAY:%.*]] = alloca { ptr, { %ArrayBase, [2 x ptr addrspace(1)] } }
; ROOTS: @llvm.cj.gc.statepoint({{.*}}@borrow, {{.*}}[ "struct-live"(ptr [[ARRAY]]) ]
  %array = call ptr addrspace(1) @CJ_MCC_NewArray(ptr @array.ti, i64 2)
  %element = getelementptr inbounds i8, ptr addrspace(1) %array, i64 16
  call void (ptr addrspace(1), ptr addrspace(1), ptr addrspace(1), ...) @llvm.cj.gcwrite.ref(ptr addrspace(1) %value, ptr addrspace(1) %array, ptr addrspace(1) %element)
  call void @borrow(ptr addrspace(1) %array)
  ret void
}

define void @capture_allocations() gc "cangjie" {
; HEAP-LABEL: define void @capture_allocations(
; HEAP-NOT: alloca
; HEAP: %object = call ptr addrspace(1) @CJ_MCC_NewObject(
; HEAP-NEXT: %array = call ptr addrspace(1) @CJ_MCC_NewArray(
; HEAP-NEXT: call void @capture(ptr addrspace(1) %object)
; HEAP-NEXT: call void @capture(ptr addrspace(1) %array)
  %object = call ptr addrspace(1) @CJ_MCC_NewObject(ptr @cell.ti, i32 16)
  %array = call ptr addrspace(1) @CJ_MCC_NewArray(ptr @array.ti, i64 2)
  call void @capture(ptr addrspace(1) %object)
  call void @capture(ptr addrspace(1) %array)
  ret void
}

define ptr addrspace(1) @return_argument() gc "cangjie" {
; HEAP-LABEL: define ptr addrspace(1) @return_argument(
; HEAP-NOT: alloca
; HEAP: %object = call ptr addrspace(1) @CJ_MCC_NewObject(
; HEAP-NEXT: %result = call ptr addrspace(1) @identity(ptr addrspace(1) %object)
; HEAP-NEXT: ret ptr addrspace(1) %result
  %object = call ptr addrspace(1) @CJ_MCC_NewObject(ptr @cell.ti, i32 16)
  %result = call ptr addrspace(1) @identity(ptr addrspace(1) %object)
  ret ptr addrspace(1) %result
}

; The declaration can return a field even with readonly and nocapture.
define void @capture_field() gc "cangjie" {
; PROMOTE-LABEL: define void @capture_field(
; PROMOTE: alloca { ptr, %Holder }, align 8, !ea_val
; PROMOTE: %child = call ptr addrspace(1) @CJ_MCC_NewObject(ptr @cell.ti,
; PROMOTE-NOT: @CJ_MCC_NewObject(
; PROMOTE: call ptr addrspace(1) @read_field(
  %child = call ptr addrspace(1) @CJ_MCC_NewObject(ptr @cell.ti, i32 16)
  %holder = call ptr addrspace(1) @CJ_MCC_NewObject(ptr @holder.ti, i32 16)
  %field = getelementptr inbounds i8, ptr addrspace(1) %holder, i64 8
  call void (ptr addrspace(1), ptr addrspace(1), ptr addrspace(1), ...) @llvm.cj.gcwrite.ref(ptr addrspace(1) %child, ptr addrspace(1) %holder, ptr addrspace(1) %field)
  %loaded = call ptr addrspace(1) @read_field(ptr addrspace(1) %holder)
  call void @llvm.cj.gcwrite.static.ref(ptr addrspace(1) %loaded, ptr @heap.ref)
  ret void
}

; A field can expose the container itself through a separately loaded pointer.
define ptr addrspace(1) @capture_self_reference() gc "cangjie" {
; HEAP-LABEL: define ptr addrspace(1) @capture_self_reference(
; HEAP-NOT: alloca
; HEAP: %holder = call ptr addrspace(1) @CJ_MCC_NewObject(
; HEAP: %loaded = call ptr addrspace(1) @read_field(ptr addrspace(1) %holder)
; HEAP-NEXT: ret ptr addrspace(1) %loaded
  %holder = call ptr addrspace(1) @CJ_MCC_NewObject(ptr @holder.ti, i32 16)
  %field = getelementptr inbounds i8, ptr addrspace(1) %holder, i64 8
  call void (ptr addrspace(1), ptr addrspace(1), ptr addrspace(1), ...) @llvm.cj.gcwrite.ref(ptr addrspace(1) %holder, ptr addrspace(1) %holder, ptr addrspace(1) %field)
  %loaded = call ptr addrspace(1) @read_field(ptr addrspace(1) %holder)
  ret ptr addrspace(1) %loaded
}

; The same argument can be captured through a second, unannotated parameter.
define void @capture_second_argument() gc "cangjie" {
; HEAP-LABEL: define void @capture_second_argument(
; HEAP-NOT: alloca
; HEAP: %holder = call ptr addrspace(1) @CJ_MCC_NewObject(
; HEAP: %child = call ptr addrspace(1) @CJ_MCC_NewObject(
; HEAP: call void @capture_alias(ptr addrspace(1) %holder, ptr addrspace(1) %holder)
  %holder = call ptr addrspace(1) @CJ_MCC_NewObject(ptr @holder.ti, i32 16)
  %child = call ptr addrspace(1) @CJ_MCC_NewObject(ptr @cell.ti, i32 16)
  %field = getelementptr inbounds i8, ptr addrspace(1) %holder, i64 8
  call void (ptr addrspace(1), ptr addrspace(1), ptr addrspace(1), ...) @llvm.cj.gcwrite.ref(ptr addrspace(1) %child, ptr addrspace(1) %holder, ptr addrspace(1) %field)
  call void @capture_alias(ptr addrspace(1) %holder, ptr addrspace(1) %holder)
  ret void
}

; Struct liveness does not register a writeonly nocapture parameter at its call.
define void @writeonly_field() gc "cangjie" {
; HEAP-LABEL: define void @writeonly_field(
; HEAP-NOT: alloca
; HEAP: %holder = call ptr addrspace(1) @CJ_MCC_NewObject(
; HEAP-NEXT: call void @overwrite(ptr addrspace(1) %holder)
  %holder = call ptr addrspace(1) @CJ_MCC_NewObject(ptr @holder.ti, i32 16)
  call void @overwrite(ptr addrspace(1) %holder)
  ret void
}

define void @no_memory_access() gc "cangjie" {
; PROMOTE-LABEL: define void @no_memory_access(
; PROMOTE-DAG: alloca { ptr, %Cell }, align 8, !ea_val
; PROMOTE-DAG: alloca { ptr, %Holder }, align 8, !ea_val
; PROMOTE-NOT: @CJ_MCC_NewObject(
; PROMOTE: call void @ignore(
  %holder = call ptr addrspace(1) @CJ_MCC_NewObject(ptr @holder.ti, i32 16)
  %child = call ptr addrspace(1) @CJ_MCC_NewObject(ptr @cell.ti, i32 16)
  %field = getelementptr inbounds i8, ptr addrspace(1) %holder, i64 8
  call void (ptr addrspace(1), ptr addrspace(1), ptr addrspace(1), ...) @llvm.cj.gcwrite.ref(ptr addrspace(1) %child, ptr addrspace(1) %holder, ptr addrspace(1) %field)
  call void @ignore(ptr addrspace(1) nocapture %holder)
  ret void
}

; An opaque call may write the payload. A new allocation starts zeroed even
; when stack storage is reused on the next iteration.
define void @borrow_in_loop(i32 %count) gc "cangjie" {
; PROMOTE-LABEL: define void @borrow_in_loop(
; PROMOTE: alloca { ptr, %Cell }, align 8, !ea_val
; PROMOTE-NOT: @CJ_MCC_NewObject(
; PROMOTE: loop:
; PROMOTE: call void @llvm.memset
; PROMOTE: call void @borrow(
entry:
  br label %loop

loop:
  %n = phi i32 [ %count, %entry ], [ %next, %loop ]
  %cell = call ptr addrspace(1) @CJ_MCC_NewObject(ptr @cell.ti, i32 16)
  call void @borrow(ptr addrspace(1) %cell)
  %next = sub i32 %n, 1
  %done = icmp eq i32 %next, 0
  br i1 %done, label %exit, label %loop

exit:
  ret void
}

!0 = !{%Cell undef}
!1 = !{%Holder undef}
!2 = !{%ArrayLayout undef}
