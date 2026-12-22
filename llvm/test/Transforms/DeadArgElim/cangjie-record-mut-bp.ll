; RUN: opt -passes=deadargelim -S < %s | FileCheck %s
; The base after a record_mut receiver has no IR uses until statepoints are
; rewritten, but it must live as long as the receiver does.

declare void @g()
@sink = external global i8

; Without its base, %this would be paired with the trailing managed argument.
define internal ptr addrspace(1) @trailing_managed(ptr addrspace(1) %this, ptr addrspace(1) %base, ptr addrspace(1) %other) "record_mut" gc "cangjie" {
; CHECK-LABEL: define internal ptr addrspace(1) @trailing_managed(
; CHECK-SAME: ptr addrspace(1) %this, ptr addrspace(1) %base, ptr addrspace(1) %other) [[MUT:#[0-9]+]] gc "cangjie"
  call void @g()
  store i8 0, ptr addrspace(1) %other
  ret ptr addrspace(1) %this
}

define private void @sret(ptr sret(i8) %out, ptr addrspace(1) %this, ptr addrspace(1) %base, i32 %unused) "record_mut" gc "cangjie" {
; CHECK-LABEL: define private void @sret(
; CHECK-SAME: ptr sret(i8) %out, ptr addrspace(1) %this, ptr addrspace(1) %base) [[MUT]] gc "cangjie"
  call void @g()
  %v = load i8, ptr addrspace(1) %this
  store i8 %v, ptr %out
  ret void
}

; Dropping a dead sret moves the receiver and its base together.
define internal void @dead_sret(ptr sret(i8) %out, ptr addrspace(1) %this, ptr addrspace(1) %base) "record_mut" gc "cangjie" {
; CHECK-LABEL: define internal void @dead_sret(
; CHECK-SAME: ptr addrspace(1) %this, ptr addrspace(1) %base) [[MUT]] gc "cangjie"
  %v = load i8, ptr addrspace(1) %this
  store i8 %v, ptr @sink
  ret void
}

; %this only becomes live once @inner's receiver does.
define internal i8 @outer(ptr addrspace(1) %this, ptr addrspace(1) %base) "record_mut" gc "cangjie" {
; CHECK-LABEL: define internal i8 @outer(
; CHECK-SAME: ptr addrspace(1) %this, ptr addrspace(1) %base) [[MUT]] gc "cangjie"
  %v = call i8 @inner(ptr addrspace(1) %this, ptr addrspace(1) null)
  ret i8 %v
}

define internal i8 @inner(ptr addrspace(1) %this, ptr addrspace(1) %base) "record_mut" gc "cangjie" {
; CHECK-LABEL: define internal i8 @inner(
; CHECK-SAME: ptr addrspace(1) %this, ptr addrspace(1) %base) [[MUT]] gc "cangjie"
  %v = load i8, ptr addrspace(1) %this
  ret i8 %v
}

; A dead receiver goes away with its base, and so does the attribute that would
; otherwise describe the remaining arguments.
define internal void @dead_this(ptr addrspace(1) %this, ptr addrspace(1) %base, ptr addrspace(1) %a, ptr addrspace(1) %b) "record_mut" gc "cangjie" {
; CHECK-LABEL: define internal void @dead_this(
; CHECK-SAME: ptr addrspace(1) %a, ptr addrspace(1) %b) gc "cangjie"
  store i8 0, ptr addrspace(1) %a
  store i8 0, ptr addrspace(1) %b
  ret void
}

; A base with uses of its own survives as an ordinary argument.
define internal void @dead_this_live_base(ptr addrspace(1) %this, ptr addrspace(1) %base, ptr addrspace(1) %a) "record_mut" gc "cangjie" {
; CHECK-LABEL: define internal void @dead_this_live_base(
; CHECK-SAME: ptr addrspace(1) %base, ptr addrspace(1) %a) gc "cangjie"
  store i8 0, ptr addrspace(1) %base
  store i8 0, ptr addrspace(1) %a
  ret void
}

; Only the pair is special: other unused managed arguments are still removed.
define internal ptr addrspace(1) @not_mut(ptr addrspace(1) %p, ptr addrspace(1) %unused) gc "cangjie" {
; CHECK-LABEL: define internal ptr addrspace(1) @not_mut(
; CHECK-SAME: ptr addrspace(1) %p) gc "cangjie"
  ret ptr addrspace(1) %p
}

define ptr addrspace(1) @caller(ptr addrspace(1) %p, ptr addrspace(1) %q, ptr %buf) gc "cangjie" {
; CHECK-LABEL: define ptr addrspace(1) @caller(
; CHECK: call ptr addrspace(1) @trailing_managed(ptr addrspace(1) %p, ptr addrspace(1) %q, ptr addrspace(1) %q)
  %v = call ptr addrspace(1) @trailing_managed(ptr addrspace(1) %p, ptr addrspace(1) %q, ptr addrspace(1) %q)
  call void @sret(ptr sret(i8) %buf, ptr addrspace(1) %p, ptr addrspace(1) %q, i32 0)
  call void @dead_sret(ptr sret(i8) %buf, ptr addrspace(1) %p, ptr addrspace(1) %q)
  %o = call i8 @outer(ptr addrspace(1) %p, ptr addrspace(1) %q)
  store volatile i8 %o, ptr %buf
  call void @dead_this(ptr addrspace(1) %p, ptr addrspace(1) %q, ptr addrspace(1) %p, ptr addrspace(1) %q)
  call void @dead_this_live_base(ptr addrspace(1) %p, ptr addrspace(1) %q, ptr addrspace(1) %p)
  %n = call ptr addrspace(1) @not_mut(ptr addrspace(1) %v, ptr addrspace(1) %q)
  ret ptr addrspace(1) %n
}

; CHECK: attributes [[MUT]] = { "record_mut" }
