; REQUIRES: x86-registered-target, aarch64-registered-target
; RUN: split-file %s %t
; RUN: llc -mtriple=x86_64-pc-windows-msvc -cangjie-pipeline %t/win.ll -o - | FileCheck %s
; RUN: llc -mtriple=aarch64-unknown-linux-gnu -mattr=+sve -cangjie-pipeline %t/sve.ll -o - | FileCheck %s --check-prefix=SVE

;--- win.ll

@vector_sink = external global <2 x i64>
declare void @callee()
declare token @llvm.cj.gc.statepoint(...)

; Win64 passes these trailing values through hidden caller-stack pointers.
; CHECK: .org .Lmethod_desc.{{.*}}vector_arg+28, 0
; CHECK-NEXT: .long 1{{$}}
define void @vector_arg(i64 %n, <2 x i64> %arg) gc "cangjie" {
  %t = call token (...) @llvm.cj.gc.statepoint(i64 0, i32 0, void ()* @callee, i32 0, i32 0)
  store volatile <2 x i64> %arg, <2 x i64>* @vector_sink
  ret void
}

; CHECK: .org .Lmethod_desc.{{.*}}extended_arg+28, 0
; CHECK-NEXT: .long 1{{$}}
define void @extended_arg(i64 %n, x86_fp80 %arg) gc "cangjie" {
  %t = call token (...) @llvm.cj.gc.statepoint(i64 0, i32 0, void ()* @callee, i32 0, i32 0)
  ret void
}

!llvm.module.flags = !{!0}
!0 = !{i32 1, !"Cangjie_PACKAGE_ID", !"strict"}

;--- sve.ll
; The ninth SVE argument exhausts the argument vector registers.
; SVE: .org .Lmethod_desc.{{.*}}scalable_arg+28, 0
; SVE-NEXT: .word 1{{$}}
define void @scalable_arg(<vscale x 2 x i64> %a, <vscale x 2 x i64> %b,
                          <vscale x 2 x i64> %c, <vscale x 2 x i64> %d,
                          <vscale x 2 x i64> %e, <vscale x 2 x i64> %f,
                          <vscale x 2 x i64> %g, <vscale x 2 x i64> %h,
                          <vscale x 2 x i64> %i) gc "cangjie" {
  ret void
}

!llvm.module.flags = !{!0}
!0 = !{i32 1, !"Cangjie_PACKAGE_ID", !"strict"}
