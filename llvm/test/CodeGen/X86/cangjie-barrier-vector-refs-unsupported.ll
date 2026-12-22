; RUN: split-file %s %t
; RUN: not --crash llc -mtriple=x86_64-unknown-linux-gnu -filetype=null %t/volatile.ll 2>&1 | FileCheck %s --check-prefix=ORDERED
; RUN: not --crash llc -mtriple=x86_64-unknown-linux-gnu -filetype=null %t/atomic.ll 2>&1 | FileCheck %s --check-prefix=ORDERED
; RUN: not --crash llc -mtriple=x86_64-unknown-linux-gnu -mattr=+avx512f,+avx512vl -filetype=null %t/gather.ll 2>&1 | FileCheck %s --check-prefix=GATHER
; RUN: not --crash llc -mtriple=x86_64-unknown-linux-gnu -mattr=+avx512f,+avx512vl -filetype=null %t/scatter.ll 2>&1 | FileCheck %s --check-prefix=SCATTER

; Vector accesses that cannot be split into barriers must not reach the
; selector, which would load or store the encoded words as plain references.

; ORDERED: cannot add a GC barrier to a volatile, atomic or scalable vector access to heap references
; GATHER: cannot add GC barriers to llvm.masked.gather.{{.*}} of heap references
; SCATTER: cannot add GC barriers to llvm.masked.scatter.{{.*}} of heap references

;--- volatile.ll
define <2 x ptr addrspace(1)> @f(ptr addrspace(1) %slot) gc "cangjie" {
  %refs = load volatile <2 x ptr addrspace(1)>, ptr addrspace(1) %slot, align 8
  ret <2 x ptr addrspace(1)> %refs
}

;--- atomic.ll
define void @f(ptr addrspace(1) %slot, <2 x ptr addrspace(1)> %refs) gc "cangjie" {
  store atomic <2 x ptr addrspace(1)> %refs, ptr addrspace(1) %slot unordered, align 16
  ret void
}

;--- gather.ll
define <2 x ptr addrspace(1)> @f(<2 x ptr addrspace(1)> %slots, <2 x i1> %mask) gc "cangjie" {
  %refs = call <2 x ptr addrspace(1)> @llvm.masked.gather.v2p1.v2p1(<2 x ptr addrspace(1)> align 8 %slots, <2 x i1> %mask, <2 x ptr addrspace(1)> poison)
  ret <2 x ptr addrspace(1)> %refs
}

;--- scatter.ll
define void @f(<2 x ptr addrspace(1)> %slots, <2 x i1> %mask, <2 x ptr addrspace(1)> %refs) gc "cangjie" {
  call void @llvm.masked.scatter.v2p1.v2p1(<2 x ptr addrspace(1)> %refs, <2 x ptr addrspace(1)> align 8 %slots, <2 x i1> %mask)
  ret void
}
