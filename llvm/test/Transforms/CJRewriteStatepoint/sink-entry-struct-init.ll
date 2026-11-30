; RUN: opt -passes='default<O2>' --cangjie-pipeline -S < %s | FileCheck %s

; The frontend zeroes every struct alloca in the entry block.  At O2 the
; struct-live analysis sinks that initializer to the nearest common dominator
; of the other uses when the slot is only used on a path that runs at most
; once, so the entry safepoint poll no longer reports the slot and the hot
; path does not store to it.  Every case below keeps the initializer when the
; slot can be observed, or could be scanned by the GC, before that point.

target datalayout = "e-m:e-p270:32:32-p271:32:32-p272:64:64-i64:64-f80:128-n8:16:32:64-S128"
target triple = "x86_64-unknown-linux-gnu"

%String = type { i8 addrspace(1)*, i32, i32 }

declare void @llvm.cj.memset.p0i8(i8*, i8, i64, i1)
declare void @make(%String* sret(%String))
declare void @consume(%String*)
declare void @work()
declare void @throw_it(%String*) noreturn

; Positive: the slot is only used on the cold path.  The entry poll must not
; report it, and the zero stores must sit in %cold before the sret call.
; CHECK-LABEL: define void @cold_only(
; CHECK: allocas:
; CHECK-NOT: store
; CHECK: @llvm.cj.gc.statepoint{{.*}}@CJ_MCC_HandleSafepoint
; CHECK-NOT: "struct-live"(%String* %s)
; CHECK: cold:
; CHECK-NEXT: store i8 addrspace(1)* null
; CHECK: @llvm.cj.gc.statepoint{{.*}}@make
define void @cold_only(i1 %c) gc "cangjie" {
allocas:
  %s = alloca %String, align 8
  %s.i8 = bitcast %String* %s to i8*
  call void @llvm.cj.memset.p0i8(i8* align 8 %s.i8, i8 0, i64 16, i1 false)
  store %String zeroinitializer, %String* %s, align 8
  br i1 %c, label %cold, label %hot

hot:
  call void @work()
  ret void

cold:
  call void @make(%String* sret(%String) %s)
  call void @throw_it(%String* %s)
  unreachable
}
