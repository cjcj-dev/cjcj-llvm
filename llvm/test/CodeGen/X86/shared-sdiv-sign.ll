; RUN: llc -mtriple=x86_64 -mattr=+sse2 -verify-machineinstrs < %s | FileCheck %s
; RUN: sed 's/i8 3/i8 -3/g' %s | llc -mtriple=x86_64 -mattr=+sse2 -verify-machineinstrs | FileCheck %s --check-prefix=NEG
;
; Two positive divisors share a byte sign mask. For a negative divisor the
; correction still comes from the intermediate quotient.
; CHECK-LABEL: divide:
; CHECK-NOT: psrlw $7
; CHECK: pcmpgtb
; CHECK-NOT: pcmpgtb
; CHECK-NOT: psrlw $7
; CHECK: retq
; NEG-LABEL: divide:
; NEG: psrlw $7
; NEG: retq
define <16 x i8> @divide(<16 x i8> %x, ptr %p) {
  %a = sdiv <16 x i8> %x, <i8 3, i8 3, i8 3, i8 3, i8 3, i8 3, i8 3, i8 3, i8 3, i8 3, i8 3, i8 3, i8 3, i8 3, i8 3, i8 3>
  %b = sdiv <16 x i8> %x, <i8 15, i8 15, i8 15, i8 15, i8 15, i8 15, i8 15, i8 15, i8 15, i8 15, i8 15, i8 15, i8 15, i8 15, i8 15, i8 15>
  store <16 x i8> %a, ptr %p
  ret <16 x i8> %b
}
