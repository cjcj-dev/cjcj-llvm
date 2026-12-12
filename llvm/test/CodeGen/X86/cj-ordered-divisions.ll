; RUN: llc -mtriple=x86_64 -mcpu=generic -mattr=-avx -verify-machineinstrs < %s | FileCheck %s
; RUN: sed 's/gc "cangjie"//' %s | llc -mtriple=x86_64 -mattr=-avx | FileCheck %s --check-prefix=SCALAR
; RUN: sed 's/i64 1$/i64 2/' %s | llc -mtriple=x86_64 -mattr=-avx | FileCheck %s --check-prefix=SCALAR
; RUN: sed 's/gc "cangjie"/strictfp gc "cangjie"/' %s | llc -mtriple=x86_64 -mattr=-avx | FileCheck %s --check-prefix=SCALAR

; Only the independent quotients may be packed. Accumulate low then high.
; CHECK-LABEL: sum:
; CHECK: divpd [[D:%xmm[0-9]+]], [[Q:%xmm[0-9]+]]
; CHECK: addsd [[Q]], [[ACC:%xmm[0-9]+]]
; CHECK: unpckhpd [[Q]], [[Q]]
; CHECK: addsd [[Q]], [[ACC]]
; SCALAR-LABEL: sum:
; SCALAR-COUNT-2: divsd
define double @sum(double %seed, ptr %p, double %x, double %y) gc "cangjie" {
  %a = load double, ptr %p, align 1
  %q = fdiv double %a, %x
  %partial = fadd double %seed, %q
  %next = getelementptr double, ptr %p, i64 1
  %b = load double, ptr %next, align 1
  %r = fdiv double %b, %y
  %result = fadd double %partial, %r
  ret double %result
}
