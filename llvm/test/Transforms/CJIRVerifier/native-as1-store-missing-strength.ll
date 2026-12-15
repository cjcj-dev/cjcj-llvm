; REQUIRES: x86-registered-target
; RUN: not --crash opt --opaque-pointers -passes=cj-ir-verifier -disable-output %s 2>&1 | FileCheck %s --check-prefix=VERIFY
; RUN: not --crash llc --opaque-pointers --cangjie-pipeline -mtriple=x86_64-unknown-linux-gnu -o /dev/null %s 2>&1 | FileCheck %s --check-prefix=LOWER
;
; Verify both CJIRVerifier and CJBarrierLowering fail closed on a managed native
; AS1 reference store that omits explicit cj_strength metadata (P1-1).

; VERIFY: Managed AS1 reference store must specify explicit cj_strength.
; LOWER: Managed AS1 reference store missing explicit cj_strength
define void @missing_strength_store(ptr addrspace(1) %slot, ptr addrspace(1) %val) gc "cangjie" {
entry:
  store ptr addrspace(1) %val, ptr addrspace(1) %slot, align 8
  ret void
}
