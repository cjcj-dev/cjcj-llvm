; RUN: opt -passes=cj-runtime-lowering,verify -S < %s | FileCheck %s

%Payload = type { i8 addrspace(1)* }
%TypeInfo = type { i8*, i8, i8, i16, i32, i8*, i32, i8, i8, i32*, i8*, i8*, i8*, i8*, i8*, i8* }

@Int64.ti = external global %TypeInfo, !RelatedType !0 #0
@box.ti = external global %TypeInfo, !RelatedType !1 #1
@layout = external global %Payload
@global_root = external global i8 addrspace(1)*

declare i8 addrspace(1)* @llvm.cj.alloca.generic(i8*, i32)
declare void @llvm.cj.gcwrite.ref(i8 addrspace(1)*, i8 addrspace(1)*, i8 addrspace(1)* addrspace(1)*, ...)
declare void @llvm.cj.gcwrite.static.ref(i8 addrspace(1)*, i8 addrspace(1)**)
declare i8 addrspace(1)* @llvm.cj.gcread.ref(i8 addrspace(1)*, i8 addrspace(1)* addrspace(1)*)
declare void @llvm.cj.gcwrite.generic(i8 addrspace(1)*, i8 addrspace(1)*, i8 addrspace(1)*, i32)
declare void @llvm.cj.gcread.generic(i8 addrspace(1)*, i8 addrspace(1)*, i8 addrspace(1)*, i32)
declare void @llvm.cj.assign.generic(i8 addrspace(1)*, i8 addrspace(1)*, i8*)
declare void @llvm.cj.atomic.store(i8 addrspace(1)*, i8 addrspace(1)*, i8 addrspace(1)* addrspace(1)*, i32)
declare void @llvm.cj.throw.exception(i8 addrspace(1)*)
declare void @sink(i8 addrspace(1)*) gc "cangjie"

; Test 1: Escaped via llvm.cj.gcwrite.ref (value operand 0) MUST stay on heap.
; CHECK-LABEL: define void @escape_via_gcwrite_ref(
; CHECK-NOT:   alloca {
; CHECK:       call noalias i8 addrspace(1)* @CJ_MCC_NewObject(i8* bitcast (%TypeInfo* @Int64.ti to i8*), i32 16)
define void @escape_via_gcwrite_ref(i8 addrspace(1)* %holder, i8 addrspace(1)* addrspace(1)* %slot) gc "cangjie" {
entry:
  %box = call i8 addrspace(1)* @llvm.cj.alloca.generic(i8* bitcast (%TypeInfo* @Int64.ti to i8*), i32 8)
  call void (i8 addrspace(1)*, i8 addrspace(1)*, i8 addrspace(1)* addrspace(1)*, ...) @llvm.cj.gcwrite.ref(i8 addrspace(1)* %box, i8 addrspace(1)* %holder, i8 addrspace(1)* addrspace(1)* %slot)
  ret void
}

; Test 2: Escaped via llvm.cj.gcwrite.static.ref (value operand 0) MUST stay on heap.
; CHECK-LABEL: define void @escape_via_gcwrite_static_ref(
; CHECK-NOT:   alloca {
; CHECK:       call noalias i8 addrspace(1)* @CJ_MCC_NewObject(i8* bitcast (%TypeInfo* @Int64.ti to i8*), i32 16)
define void @escape_via_gcwrite_static_ref() gc "cangjie" {
entry:
  %box = call i8 addrspace(1)* @llvm.cj.alloca.generic(i8* bitcast (%TypeInfo* @Int64.ti to i8*), i32 8)
  call void @llvm.cj.gcwrite.static.ref(i8 addrspace(1)* %box, i8 addrspace(1)** @global_root)
  ret void
}

; Test 3a: Flowing through PHINode into llvm.cj.gcwrite.ref MUST stay on heap.
; CHECK-LABEL: define void @escape_via_phi_gcwrite_ref(
; CHECK-NOT:   alloca {
; CHECK:       call noalias i8 addrspace(1)* @CJ_MCC_NewObject(i8* bitcast (%TypeInfo* @Int64.ti to i8*), i32 16)
define void @escape_via_phi_gcwrite_ref(i1 %cond, i8 addrspace(1)* %other, i8 addrspace(1)* %holder, i8 addrspace(1)* addrspace(1)* %slot) gc "cangjie" {
entry:
  br i1 %cond, label %then, label %merge
then:
  %box = call i8 addrspace(1)* @llvm.cj.alloca.generic(i8* bitcast (%TypeInfo* @Int64.ti to i8*), i32 8)
  br label %merge
merge:
  %p = phi i8 addrspace(1)* [ %box, %then ], [ %other, %entry ]
  call void (i8 addrspace(1)*, i8 addrspace(1)*, i8 addrspace(1)* addrspace(1)*, ...) @llvm.cj.gcwrite.ref(i8 addrspace(1)* %p, i8 addrspace(1)* %holder, i8 addrspace(1)* addrspace(1)* %slot)
  ret void
}

; Test 3b: Flowing through PHINode into ret MUST stay on heap.
; CHECK-LABEL: define i8 addrspace(1)* @escape_via_phi_ret(
; CHECK-NOT:   alloca {
; CHECK:       call noalias i8 addrspace(1)* @CJ_MCC_NewObject(i8* bitcast (%TypeInfo* @Int64.ti to i8*), i32 16)
define i8 addrspace(1)* @escape_via_phi_ret(i1 %cond, i8 addrspace(1)* %other) gc "cangjie" {
entry:
  br i1 %cond, label %then, label %merge
then:
  %box = call i8 addrspace(1)* @llvm.cj.alloca.generic(i8* bitcast (%TypeInfo* @Int64.ti to i8*), i32 8)
  br label %merge
merge:
  %p = phi i8 addrspace(1)* [ %box, %then ], [ %other, %entry ]
  ret i8 addrspace(1)* %p
}

; Test 3c: Flowing through PHINode into call MUST stay on heap.
; CHECK-LABEL: define void @escape_via_phi_call(
; CHECK-NOT:   alloca {
; CHECK:       call noalias i8 addrspace(1)* @CJ_MCC_NewObject(i8* bitcast (%TypeInfo* @Int64.ti to i8*), i32 16)
define void @escape_via_phi_call(i1 %cond, i8 addrspace(1)* %other) gc "cangjie" {
entry:
  br i1 %cond, label %then, label %merge
then:
  %box = call i8 addrspace(1)* @llvm.cj.alloca.generic(i8* bitcast (%TypeInfo* @Int64.ti to i8*), i32 8)
  br label %merge
merge:
  %p = phi i8 addrspace(1)* [ %box, %then ], [ %other, %entry ]
  call void @sink(i8 addrspace(1)* %p)
  ret void
}

; Test 4: Flowing through SelectInst into llvm.cj.gcwrite.ref MUST stay on heap.
; CHECK-LABEL: define void @escape_via_select_gcwrite_ref(
; CHECK-NOT:   alloca {
; CHECK:       call noalias i8 addrspace(1)* @CJ_MCC_NewObject(i8* bitcast (%TypeInfo* @Int64.ti to i8*), i32 16)
define void @escape_via_select_gcwrite_ref(i1 %cond, i8 addrspace(1)* %other, i8 addrspace(1)* %holder, i8 addrspace(1)* addrspace(1)* %slot) gc "cangjie" {
entry:
  %box = call i8 addrspace(1)* @llvm.cj.alloca.generic(i8* bitcast (%TypeInfo* @Int64.ti to i8*), i32 8)
  %sel = select i1 %cond, i8 addrspace(1)* %box, i8 addrspace(1)* %other
  call void (i8 addrspace(1)*, i8 addrspace(1)*, i8 addrspace(1)* addrspace(1)*, ...) @llvm.cj.gcwrite.ref(i8 addrspace(1)* %sel, i8 addrspace(1)* %holder, i8 addrspace(1)* addrspace(1)* %slot)
  ret void
}

; Test 5a: Escaped via llvm.cj.atomic.store MUST stay on heap.
; CHECK-LABEL: define void @escape_via_atomic_store(
; CHECK-NOT:   alloca {
; CHECK:       call noalias i8 addrspace(1)* @CJ_MCC_NewObject(i8* bitcast (%TypeInfo* @Int64.ti to i8*), i32 16)
define void @escape_via_atomic_store(i8 addrspace(1)* %holder, i8 addrspace(1)* addrspace(1)* %slot) gc "cangjie" {
entry:
  %box = call i8 addrspace(1)* @llvm.cj.alloca.generic(i8* bitcast (%TypeInfo* @Int64.ti to i8*), i32 8)
  call void @llvm.cj.atomic.store(i8 addrspace(1)* %box, i8 addrspace(1)* %holder, i8 addrspace(1)* addrspace(1)* %slot, i32 5)
  ret void
}

; Test 5b: Escaped via llvm.cj.throw.exception MUST stay on heap.
; CHECK-LABEL: define void @escape_via_throw_exception(
; CHECK-NOT:   alloca {
; CHECK:       call noalias i8 addrspace(1)* @CJ_MCC_NewObject(i8* bitcast (%TypeInfo* @Int64.ti to i8*), i32 16)
define void @escape_via_throw_exception() gc "cangjie" {
entry:
  %box = call i8 addrspace(1)* @llvm.cj.alloca.generic(i8* bitcast (%TypeInfo* @Int64.ti to i8*), i32 8)
  call void @llvm.cj.throw.exception(i8 addrspace(1)* %box)
  ret void
}

; Test 5c: Escaped via raw store into memory slot MUST stay on heap.
; CHECK-LABEL: define void @escape_via_raw_store(
; CHECK-NOT:   alloca {
; CHECK:       call noalias i8 addrspace(1)* @CJ_MCC_NewObject(i8* bitcast (%TypeInfo* @Int64.ti to i8*), i32 16)
define void @escape_via_raw_store(i8 addrspace(1)** %slot) gc "cangjie" {
entry:
  %box = call i8 addrspace(1)* @llvm.cj.alloca.generic(i8* bitcast (%TypeInfo* @Int64.ti to i8*), i32 8)
  %f = freeze i8 addrspace(1)* %box
  store i8 addrspace(1)* %f, i8 addrspace(1)** %slot, align 8
  ret void
}

; Test 5d: Escaped via insertvalue aggregate return MUST stay on heap.
; CHECK-LABEL: define { i8 addrspace(1)*, i64 } @escape_via_insertvalue_ret(
; CHECK-NOT:   alloca {
; CHECK:       call noalias i8 addrspace(1)* @CJ_MCC_NewObject(i8* bitcast (%TypeInfo* @Int64.ti to i8*), i32 16)
define { i8 addrspace(1)*, i64 } @escape_via_insertvalue_ret(i64 %v) gc "cangjie" {
entry:
  %box = call i8 addrspace(1)* @llvm.cj.alloca.generic(i8* bitcast (%TypeInfo* @Int64.ti to i8*), i32 8)
  %a0 = insertvalue { i8 addrspace(1)*, i64 } undef, i8 addrspace(1)* %box, 0
  %a1 = insertvalue { i8 addrspace(1)*, i64 } %a0, i64 %v, 1
  ret { i8 addrspace(1)*, i64 } %a1
}

; Test 5e: Escaped via ptrtoint MUST stay on heap.
; CHECK-LABEL: define i64 @escape_via_ptrtoint(
; CHECK-NOT:   alloca {
; CHECK:       call noalias i8 addrspace(1)* @CJ_MCC_NewObject(i8* bitcast (%TypeInfo* @Int64.ti to i8*), i32 16)
define i64 @escape_via_ptrtoint() gc "cangjie" {
entry:
  %box = call i8 addrspace(1)* @llvm.cj.alloca.generic(i8* bitcast (%TypeInfo* @Int64.ti to i8*), i32 8)
  %i = ptrtoint i8 addrspace(1)* %box to i64
  ret i64 %i
}

; Test 5f: Loop-carried PHINode MUST stay on heap (hoisting to one entry alloca aliases iterations).
; CHECK-LABEL: define i1 @escape_via_loop_carried_phi(
; CHECK-NOT:   alloca {
; CHECK:       call noalias i8 addrspace(1)* @CJ_MCC_NewObject(i8* bitcast (%TypeInfo* @Int64.ti to i8*), i32 16)
define i1 @escape_via_loop_carried_phi(i1 %again) gc "cangjie" {
entry:
  br label %loop
loop:
  %prev = phi i8 addrspace(1)* [ null, %entry ], [ %box, %loop ]
  %box = call i8 addrspace(1)* @llvm.cj.alloca.generic(i8* bitcast (%TypeInfo* @Int64.ti to i8*), i32 8)
  %same = icmp eq i8 addrspace(1)* %prev, %box
  br i1 %again, label %loop, label %exit
exit:
  ret i1 %same
}

; Test 5g: Self-reference stored via llvm.cj.gcwrite.ref (arg 0 AND arg 1) MUST stay on heap.
; CHECK-LABEL: define void @escape_via_self_gcwrite_ref(
; CHECK-NOT:   alloca {
; CHECK:       call noalias i8 addrspace(1)* @CJ_MCC_NewObject(i8* bitcast (%TypeInfo* @box.ti to i8*), i32 16)
define void @escape_via_self_gcwrite_ref() gc "cangjie" {
entry:
  %box = call i8 addrspace(1)* @llvm.cj.alloca.generic(i8* bitcast (%TypeInfo* @box.ti to i8*), i32 8)
  %bc = bitcast i8 addrspace(1)* %box to i8 addrspace(1)* addrspace(1)*
  %field = getelementptr i8 addrspace(1)*, i8 addrspace(1)* addrspace(1)* %bc, i32 1
  call void (i8 addrspace(1)*, i8 addrspace(1)*, i8 addrspace(1)* addrspace(1)*, ...) @llvm.cj.gcwrite.ref(i8 addrspace(1)* %box, i8 addrspace(1)* %box, i8 addrspace(1)* addrspace(1)* %field)
  ret void
}

; Test 6 (Positive Control): Strictly local box written INTO via gcwrite.ref (args 1/2),
; read via gcread.ref, and used in generic payload copy STILL lowers to stack alloca.
; CHECK-LABEL: define i8 addrspace(1)* @non_escape_local_gcwrite_and_gcread(
; CHECK:       alloca { %TypeInfo*, %Payload }, align 8
; CHECK-NOT:   @CJ_MCC_NewObject
; CHECK:       ret i8 addrspace(1)* %loaded
define i8 addrspace(1)* @non_escape_local_gcwrite_and_gcread(i8 addrspace(1)* %val, i8 addrspace(1)* %other_obj, i8 addrspace(1)* %other_field) gc "cangjie" {
entry:
  %box = call i8 addrspace(1)* @llvm.cj.alloca.generic(i8* bitcast (%TypeInfo* @box.ti to i8*), i32 8)
  %bc = bitcast i8 addrspace(1)* %box to i8 addrspace(1)* addrspace(1)*
  %field = getelementptr i8 addrspace(1)*, i8 addrspace(1)* addrspace(1)* %bc, i32 1
  call void (i8 addrspace(1)*, i8 addrspace(1)*, i8 addrspace(1)* addrspace(1)*, ...) @llvm.cj.gcwrite.ref(i8 addrspace(1)* %val, i8 addrspace(1)* %box, i8 addrspace(1)* addrspace(1)* %field)
  call void @llvm.cj.gcwrite.generic(i8 addrspace(1)* %other_obj, i8 addrspace(1)* %other_field, i8 addrspace(1)* %box, i32 8)
  call void @llvm.cj.gcread.generic(i8 addrspace(1)* %box, i8 addrspace(1)* %other_obj, i8 addrspace(1)* %other_field, i32 8)
  call void @llvm.cj.assign.generic(i8 addrspace(1)* %box, i8 addrspace(1)* %other_obj, i8* bitcast (%TypeInfo* @box.ti to i8*))
  %loaded = call i8 addrspace(1)* @llvm.cj.gcread.ref(i8 addrspace(1)* %box, i8 addrspace(1)* addrspace(1)* %field)
  ret i8 addrspace(1)* %loaded
}

attributes #0 = { "CFileKlass" "NotModifiableClass" }
attributes #1 = { "NotModifiableClass" }

!0 = !{!"Int64.Type"}
!1 = !{%Payload undef}
