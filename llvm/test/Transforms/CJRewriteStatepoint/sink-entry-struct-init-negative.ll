; RUN: opt -passes='default<O2>' --cangjie-pipeline -S < %s | FileCheck %s

; Negative cases for sinking the frontend entry zero initializer of a struct
; alloca (see sink-entry-struct-init.ll).  In each function the slot can be
; observed, or scanned by the GC, before any later block, so the initializer
; must stay in the entry block ahead of the entry safepoint poll.

target datalayout = "e-m:e-p270:32:32-p271:32:32-p272:64:64-i64:64-f80:128-n8:16:32:64-S128"
target triple = "x86_64-unknown-linux-gnu"

%String = type { i8 addrspace(1)*, i32, i32 }

declare void @llvm.cj.memset.p0i8(i8*, i8, i64, i1)
declare void @make(%String* sret(%String))
declare void @consume(%String*)
declare void @work()
declare void @throw_it(%String*) noreturn

; Negative (GC safety): the slot is used by a call in the entry block, so it
; is live at the safepoint there.  The initializer must stay in the entry,
; ahead of every safepoint.
; CHECK-LABEL: define void @entry_use(
; CHECK: allocas:
; CHECK: store i8 addrspace(1)* null
; CHECK: @llvm.cj.gc.statepoint{{.*}}@consume
define void @entry_use(i1 %c) gc "cangjie" {
allocas:
  %s = alloca %String, align 8
  %s.i8 = bitcast %String* %s to i8*
  call void @llvm.cj.memset.p0i8(i8* align 8 %s.i8, i8 0, i64 16, i1 false)
  store %String zeroinitializer, %String* %s, align 8
  call void @consume(%String* %s)
  br i1 %c, label %cold, label %hot

hot:
  ret void

cold:
  call void @make(%String* sret(%String) %s)
  call void @throw_it(%String* %s)
  unreachable
}

; Negative: the uses are inside a loop.  Re-zeroing each iteration would
; clobber the value from the previous iteration, so the initializer stays in
; the entry block.
; CHECK-LABEL: define void @loop_use(
; CHECK: allocas:
; CHECK: store i8 addrspace(1)* null
; CHECK: loop:
define void @loop_use(i64 %n) gc "cangjie" {
allocas:
  %s = alloca %String, align 8
  %s.i8 = bitcast %String* %s to i8*
  call void @llvm.cj.memset.p0i8(i8* align 8 %s.i8, i8 0, i64 16, i1 false)
  store %String zeroinitializer, %String* %s, align 8
  br label %loop

loop:
  %i = phi i64 [ 0, %allocas ], [ %i.next, %loop ]
  call void @consume(%String* %s)
  call void @make(%String* sret(%String) %s)
  %i.next = add i64 %i, 1
  %done = icmp eq i64 %i.next, %n
  br i1 %done, label %exit, label %loop

exit:
  ret void
}

; Negative: the address is merged by a select, so not every access to the
; slot is visible as a direct use.  The initializer stays in the entry.
; CHECK-LABEL: define void @select_use(
; CHECK: allocas:
; CHECK: store i8 addrspace(1)* null
define void @select_use(i1 %c, i1 %d) gc "cangjie" {
allocas:
  %s = alloca %String, align 8
  %t = alloca %String, align 8
  %s.i8 = bitcast %String* %s to i8*
  call void @llvm.cj.memset.p0i8(i8* align 8 %s.i8, i8 0, i64 16, i1 false)
  store %String zeroinitializer, %String* %s, align 8
  %t.i8 = bitcast %String* %t to i8*
  call void @llvm.cj.memset.p0i8(i8* align 8 %t.i8, i8 0, i64 16, i1 false)
  store %String zeroinitializer, %String* %t, align 8
  br i1 %c, label %cold, label %hot

hot:
  call void @work()
  ret void

cold:
  %p = select i1 %d, %String* %s, %String* %t
  call void @make(%String* sret(%String) %p)
  call void @throw_it(%String* %p)
  unreachable
}
