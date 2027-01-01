; REQUIRES: x86-registered-target, webassembly-registered-target
; DEFINE: %{run} = llc -start-before=cj-barrier-lowering -stop-after=cj-barrier-lowering
; RUN: %{run} -mtriple=x86_64-linux-gnux32 < %s | FileCheck %s --check-prefix=ILP32
; RUN: %{run} -mtriple=wasm32-unknown-wasi < %s | FileCheck %s --check-prefix=ILP32
; RUN: %{run} -mtriple=x86_64-linux-gnu < %s | FileCheck %s --check-prefix=LP64

; Runtime lengths are size_t, independent of the IR overload and ISA width.
declare void @llvm.cj.array.copy.ref.i64(ptr addrspace(1), ptr addrspace(1), ptr addrspace(1), ptr addrspace(1), i64)
declare ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1), ptr addrspace(1))

define ptr addrspace(1) @copy(ptr addrspace(1) %dst, ptr addrspace(1) %src, i64 %n) gc "cangjie" {
; ILP32-LABEL: define ptr addrspace(1) @copy(
; ILP32:       [[N:%.*]] = trunc i64 %n to i32
; ILP32:       call void @CJ_MCC_ArrayCopyRef({{.*}}i32 [[N]], {{.*}}i32 {{%.*}})
; ILP32-NOT:   load {{.*}}i64
; ILP32:       call ptr addrspace(1) @CJ_MCC_ReadRefField(
; LP64-LABEL:  define ptr addrspace(1) @copy(
; LP64:        call void @CJ_MCC_ArrayCopyRef({{.*}}i64 %n, {{.*}}i64 %n)
  call void @llvm.cj.array.copy.ref.i64(ptr addrspace(1) %dst, ptr addrspace(1) %dst, ptr addrspace(1) %src, ptr addrspace(1) %src, i64 %n)
  %ref = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %dst, ptr addrspace(1) %dst)
  ret ptr addrspace(1) %ref
}
