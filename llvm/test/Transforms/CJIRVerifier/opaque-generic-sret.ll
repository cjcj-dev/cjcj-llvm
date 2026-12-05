; RUN: split-file %s %t
; RUN: opt -opaque-pointers -passes=cj-ir-verifier -disable-output %t/generic.ll
; RUN: not --crash opt -opaque-pointers -passes=cj-ir-verifier -disable-output %t/sized.ll 2>&1 | FileCheck %s
; RUN: sed 's/addrspace(1)/addrspace(2)/' %t/generic.ll > %t/other-as.ll
; RUN: not --crash opt -opaque-pointers -passes=cj-ir-verifier -disable-output %t/other-as.ll 2>&1 | FileCheck %s --check-prefix=OTHER
; OTHER: sret must use native storage.
; OTHER: in function generic_result
; CHECK: sret must use native storage.
; CHECK: in function sized_result

;--- generic.ll
define void @generic_result(ptr addrspace(1) noalias sret(i8) %out) gc "cangjie" {
  ret void
}

;--- sized.ll
%R = type { ptr addrspace(1) }
define void @sized_result(ptr addrspace(1) noalias sret(%R) %out) gc "cangjie" {
  ret void
}
