; RUN: sed 's/) #0 {/) #0 gc "cangjie" {/' %S/reorder-reused-masked-gather2.ll | opt -slp-vectorizer -S | FileCheck %s
; RUN: opt --cangjie-pipeline -slp-vectorizer -S < %S/reorder-reused-masked-gather2.ll | FileCheck %s

; The unmanaged case in reorder-reused-masked-gather2.ll forms a vector
; GEP. Managed cast sources must still be computed individually.
; CHECK-LABEL: @foo(
; CHECK-NOT: getelementptr i8, <4 x i8 addrspace(1)*>
; CHECK: bitcast i8 addrspace(1)* {{.*}} to float addrspace(1)*
; CHECK-NOT: bitcast <4 x i8 addrspace(1)*>
; CHECK: call <4 x float> @llvm.masked.gather
