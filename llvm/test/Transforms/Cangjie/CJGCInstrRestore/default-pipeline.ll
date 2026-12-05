; RUN: opt -cangjie-pipeline -passes='default<O3>' -debug-pass-manager -disable-output %s 2>&1 | FileCheck %s --check-prefix=PASSES
; RUN: opt -cangjie-pipeline -passes='default<Os>' -debug-pass-manager -disable-output %s 2>&1 | FileCheck %s --check-prefix=PASSES
; RUN: opt -cangjie-pipeline -passes='default<Oz>' -debug-pass-manager -disable-output %s 2>&1 | FileCheck %s --check-prefix=PASSES
; RUN: opt -cangjie-pipeline -cangjie-lto -passes='default<O3>' -S %s | FileCheck %s --implicit-check-not=GC_Read_Ref_IID

; PASSES: Running pass: CJGCInstrReplace on load_ref
; PASSES: Running pass: CJGCInstrRestore on load_ref
; PASSES: Running pass: CJRewriteStatepoint on [module]

target triple = "x86_64-unknown-linux-gnu"
target datalayout = "e-m:e-p:64:64-p1:64:64"

declare i8 addrspace(1)* @llvm.cj.gcread.ref(i8 addrspace(1)*, i8 addrspace(1)* addrspace(1)*)

define i8 addrspace(1)* @load_ref(i8 addrspace(1)* %base) gc "cangjie" {
; CHECK-LABEL: define i8 addrspace(1)* @load_ref(
; CHECK: call i8 addrspace(1)* @llvm.cj.gcread.ref
  %slot = bitcast i8 addrspace(1)* %base to i8 addrspace(1)* addrspace(1)*
  %ref = call i8 addrspace(1)* @llvm.cj.gcread.ref(i8 addrspace(1)* %base, i8 addrspace(1)* addrspace(1)* %slot)
  ret i8 addrspace(1)* %ref
}
