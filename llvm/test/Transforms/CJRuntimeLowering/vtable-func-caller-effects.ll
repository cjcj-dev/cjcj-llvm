; REQUIRES: x86-registered-target
; RUN: opt --cangjie-pipeline -passes='default<O2>' -verify-each -S %s | FileCheck %s
; RUN: opt --cangjie-pipeline -cangjie-lto -passes='default<O2>' -verify-each -S %s -o %t.ll
; RUN: FileCheck %s < %t.ll
; RUN: llvm-as -opaque-pointers %t.ll -o %t.bc
; RUN: llvm-lto2 run -opaque-pointers -cangjie-pipeline -save-temps -O2 %t.bc -o %t.o -r=%t.bc,lookup,plx -r=%t.bc,caller,plx -r=%t.bc,pure,plx -r=%t.bc,A.ti, -r=%t.bc,CJ_MCC_UpdateVMT,
; RUN: llvm-dis -opaque-pointers %t.o.0.4.opt.bc -o - | FileCheck %s

target triple = "x86_64-unknown-linux-gnu"
%TypeInfo = type { ptr, i8, i8, i16, i32, ptr, i32, i8, i8, i16, ptr, ptr, ptr, ptr, ptr, ptr, ptr, ptr }
@A.ti = external global %TypeInfo #0
declare ptr @llvm.cj.get.vtable.func(ptr, i64, i64, ptr)

; CHECK-LABEL: define {{.*}}ptr @lookup(
; CHECK-NOT: readnone
; CHECK-NOT: readonly
; CHECK: %ti) {{.*}}#[[LOOKUP:[0-9]+]]
; CHECK: load
; CHECK: call void @CJ_MCC_UpdateVMT(
; CHECK: ret ptr
define dso_local ptr @lookup(ptr %ti) noinline {
  %p = call ptr @llvm.cj.get.vtable.func(ptr %ti, i64 1, i64 2, ptr @A.ti)
  ret ptr %p
}

; Explicit call-site attributes model IR imported after purity inference.
; CHECK-LABEL: define {{.*}}ptr @caller(
; CHECK-NOT: readnone
; CHECK-NOT: readonly
; CHECK: %ti) {{.*}}#[[CALLER:[0-9]+]]
; CHECK: call ptr @lookup(ptr {{(noundef )?}}%ti){{$}}
define dso_local ptr @caller(ptr %ti) noinline {
  %p = call ptr @lookup(ptr readnone %ti) readnone willreturn
  ret ptr %p
}

; CHECK-LABEL: define {{.*}}i64 @pure(
; CHECK: #[[PURE:[0-9]+]]
define dso_local i64 @pure(i64 %n) noinline {
  %plus = add i64 %n, 1
  ret i64 %plus
}

; CHECK-NOT: attributes #[[LOOKUP]] = { {{.*}}{{(readnone|readonly|writeonly|argmemonly|nosync|willreturn)}}
; CHECK-NOT: attributes #[[CALLER]] = { {{.*}}{{(readnone|readonly|writeonly|argmemonly|nosync|willreturn)}}
; CHECK: attributes #[[PURE]] = { {{.*}}readnone
attributes #0 = { "CFileKlass" }
