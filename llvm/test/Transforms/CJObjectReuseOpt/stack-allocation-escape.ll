; RUN: opt --cangjie-pipeline -passes=cj-object-reuse-opt -verify-each -S %s | FileCheck %s

; Stack-backed objects are reused by rewriting the whole alloca, so the
; alloca must not escape through any pointer derived from it. The object's
; own constructor is analyzed instead of relying on a nocapture attribute.

target datalayout = "e-m:e-p270:32:32-p271:32:32-p272:64:64-i64:64-f80:128-n8:16:32:64-S128"
target triple = "x86_64-unknown-linux-gnu"

%R = type { i8 addrspace(1)*, i64, i64 }
%TypeInfo = type { i8*, i8, i8, i16, i32 }
@info = global %TypeInfo { i8* null, i8 22, i8 65, i16 3, i32 24 } #0
@g = global %R* null
@gm = global %R addrspace(1)* null

; Only initializes fields: the receiver does not escape.
define void @"record<init>"(%R addrspace(1)* %this, i64 %len, %TypeInfo* %ti) noinline {
  %length = getelementptr %R, %R addrspace(1)* %this, i32 0, i32 2
  store i64 %len, i64 addrspace(1)* %length
  ret void
}

; Publishes the receiver from inside the constructor.
define void @"leaky<init>"(%R addrspace(1)* %this, i64 %len, %TypeInfo* %ti) noinline {
  store %R addrspace(1)* %this, %R addrspace(1)** @gm
  %length = getelementptr %R, %R addrspace(1)* %this, i32 0, i32 2
  store i64 %len, i64 addrspace(1)* %length
  ret void
}

; Body unknown, no nocapture on the receiver.
declare void @"opaque<init>"(%R addrspace(1)*, i64, %TypeInfo*)

declare void @capture(%R*)
declare void @consume(i64)

; Neither alloca escapes: the second object reuses the first.
; CHECK-LABEL: define void @stack_no_escape(
; CHECK: call void @"record<init>"(%R addrspace(1)* %acast,
; CHECK: call void @"record<init>"(%R addrspace(1)* %acast,
define void @stack_no_escape() {
  %a = alloca %R
  %b = alloca %R
  %acast = addrspacecast %R* %a to %R addrspace(1)*
  call void @"record<init>"(%R addrspace(1)* %acast, i64 1, %TypeInfo* @info)
  %bcast = addrspacecast %R* %b to %R addrspace(1)*
  call void @"record<init>"(%R addrspace(1)* %bcast, i64 8, %TypeInfo* @info)
  ret void
}

; The first alloca is published through @g before construction.
; CHECK-LABEL: define void @stack_allocation_stored(
; CHECK: call void @"record<init>"(%R addrspace(1)* %acast,
; CHECK: call void @"record<init>"(%R addrspace(1)* %bcast,
define void @stack_allocation_stored() {
  %a = alloca %R
  %b = alloca %R
  store %R* %a, %R** @g
  %acast = addrspacecast %R* %a to %R addrspace(1)*
  call void @"record<init>"(%R addrspace(1)* %acast, i64 1, %TypeInfo* @info)
  %bcast = addrspacecast %R* %b to %R addrspace(1)*
  call void @"record<init>"(%R addrspace(1)* %bcast, i64 8, %TypeInfo* @info)
  ret void
}

; The second alloca is published through a cast stored to @gm.
; CHECK-LABEL: define void @stack_recipient_stored(
; CHECK: call void @"record<init>"(%R addrspace(1)* %acast,
; CHECK: call void @"record<init>"(%R addrspace(1)* %bcast,
define void @stack_recipient_stored() {
  %a = alloca %R
  %b = alloca %R
  %acast = addrspacecast %R* %a to %R addrspace(1)*
  call void @"record<init>"(%R addrspace(1)* %acast, i64 1, %TypeInfo* @info)
  %bcast = addrspacecast %R* %b to %R addrspace(1)*
  store %R addrspace(1)* %bcast, %R addrspace(1)** @gm
  call void @"record<init>"(%R addrspace(1)* %bcast, i64 8, %TypeInfo* @info)
  ret void
}

; The first alloca is passed to a capturing call after construction.
; CHECK-LABEL: define void @stack_call_captured(
; CHECK: call void @"record<init>"(%R addrspace(1)* %acast,
; CHECK: call void @capture(%R* %a)
; CHECK: call void @"record<init>"(%R addrspace(1)* %bcast,
define void @stack_call_captured() {
  %a = alloca %R
  %b = alloca %R
  %acast = addrspacecast %R* %a to %R addrspace(1)*
  call void @"record<init>"(%R addrspace(1)* %acast, i64 1, %TypeInfo* @info)
  call void @capture(%R* %a)
  %bcast = addrspacecast %R* %b to %R addrspace(1)*
  call void @"record<init>"(%R addrspace(1)* %bcast, i64 8, %TypeInfo* @info)
  ret void
}

; The first alloca is returned to the caller.
; CHECK-LABEL: define %R addrspace(1)* @stack_returned(
; CHECK: call void @"record<init>"(%R addrspace(1)* %acast,
; CHECK: call void @"record<init>"(%R addrspace(1)* %bcast,
; CHECK: ret %R addrspace(1)* %acast
define %R addrspace(1)* @stack_returned() {
  %a = alloca %R
  %b = alloca %R
  %acast = addrspacecast %R* %a to %R addrspace(1)*
  call void @"record<init>"(%R addrspace(1)* %acast, i64 1, %TypeInfo* @info)
  %bcast = addrspacecast %R* %b to %R addrspace(1)*
  call void @"record<init>"(%R addrspace(1)* %bcast, i64 8, %TypeInfo* @info)
  ret %R addrspace(1)* %acast
}

; The first object's constructor stores its receiver to a global.
; CHECK-LABEL: define void @stack_constructor_captures(
; CHECK: call void @"leaky<init>"(%R addrspace(1)* %acast,
; CHECK: call void @"record<init>"(%R addrspace(1)* %bcast,
define void @stack_constructor_captures() {
  %a = alloca %R
  %b = alloca %R
  %acast = addrspacecast %R* %a to %R addrspace(1)*
  call void @"leaky<init>"(%R addrspace(1)* %acast, i64 1, %TypeInfo* @info)
  %bcast = addrspacecast %R* %b to %R addrspace(1)*
  call void @"record<init>"(%R addrspace(1)* %bcast, i64 8, %TypeInfo* @info)
  ret void
}

; The first object's constructor has no body to inspect and no nocapture.
; CHECK-LABEL: define void @stack_opaque_constructor(
; CHECK: call void @"opaque<init>"(%R addrspace(1)* %acast,
; CHECK: call void @"record<init>"(%R addrspace(1)* %bcast,
define void @stack_opaque_constructor() {
  %a = alloca %R
  %b = alloca %R
  %acast = addrspacecast %R* %a to %R addrspace(1)*
  call void @"opaque<init>"(%R addrspace(1)* %acast, i64 1, %TypeInfo* @info)
  %bcast = addrspacecast %R* %b to %R addrspace(1)*
  call void @"record<init>"(%R addrspace(1)* %bcast, i64 8, %TypeInfo* @info)
  ret void
}

attributes #0 = { "NotModifiableClass" }
