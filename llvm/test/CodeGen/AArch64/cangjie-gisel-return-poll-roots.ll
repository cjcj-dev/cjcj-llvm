; RUN: llc -mtriple=aarch64-linux-gnu -O0 -global-isel-abort=1 < %s | FileCheck %s
; RUN: llc -mtriple=aarch64-linux-gnu -O0 -global-isel=0 -fast-isel < %s | FileCheck %s
; RUN: llc -mtriple=aarch64-linux-gnu -O2 < %s | FileCheck %s

; The return poll's stack map must list every register that returns a managed
; reference. GlobalISel, the default at -O0, must agree with FastISel and
; SelectionDAG.

; CHECK-LABEL: .Lstack_map.one:
; CHECK:       .word .Lcj_return_pc{{[0-9]+}}-one
; CHECK:       #Idx[0]: (0x1=1), x0{{$}}
define ptr addrspace(1) @one(ptr addrspace(1) %o) gc "cangjie" {
  ret ptr addrspace(1) %o
}

; CHECK-LABEL: .Lstack_map.second_field:
; CHECK:       #Idx[0]: (0x2=2), x1{{$}}
define { i64, ptr addrspace(1) } @second_field(i64 %n, ptr addrspace(1) %o) gc "cangjie" {
  %a = insertvalue { i64, ptr addrspace(1) } poison, i64 %n, 0
  %b = insertvalue { i64, ptr addrspace(1) } %a, ptr addrspace(1) %o, 1
  ret { i64, ptr addrspace(1) } %b
}

; CHECK-LABEL: .Lstack_map.array:
; CHECK:       #Idx[0]: (0x3=3), x0, x1{{$}}
define [2 x ptr addrspace(1)] @array(ptr addrspace(1) %n, ptr addrspace(1) %o) gc "cangjie" {
  %a = insertvalue [2 x ptr addrspace(1)] poison, ptr addrspace(1) %n, 0
  %b = insertvalue [2 x ptr addrspace(1)] %a, ptr addrspace(1) %o, 1
  ret [2 x ptr addrspace(1)] %b
}

; The double takes d0 and the i1 is widened into w1, so the references end up
; in x0 and x2.
; CHECK-LABEL: .Lstack_map.mixed:
; CHECK:       #Idx[0]: (0x5=5), x0, x2{{$}}
define { double, ptr addrspace(1), i1, ptr addrspace(1) } @mixed(ptr addrspace(1) %n, ptr addrspace(1) %o) gc "cangjie" {
  %a = insertvalue { double, ptr addrspace(1), i1, ptr addrspace(1) } { double 1.0, ptr addrspace(1) null, i1 true, ptr addrspace(1) null }, ptr addrspace(1) %n, 1
  %b = insertvalue { double, ptr addrspace(1), i1, ptr addrspace(1) } %a, ptr addrspace(1) %o, 3
  ret { double, ptr addrspace(1), i1, ptr addrspace(1) } %b
}

; Other pointers are not roots.
; CHECK-LABEL: .Lstack_map.raw:
; CHECK:       //RegNums: 0{{$}}
define ptr @raw(ptr %o) gc "cangjie" {
  ret ptr %o
}

!llvm.module.flags = !{!0}
!0 = !{i32 2, !"Cangjie_PACKAGE_ID", !"test"}
