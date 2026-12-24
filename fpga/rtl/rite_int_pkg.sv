// rite_int (Integer の演算器) の演算の番号と終わり方
`timescale 1ns / 1ps
package rite_int_pkg;
  typedef enum logic [3:0] {
    I_ADD, I_SUB, I_MUL, I_DIV, I_MOD, I_LT, I_LE, I_GT, I_GE, I_AND, I_OR, I_XOR, I_SHL, I_SHR
  } int_op_t;
  // 例外になる終わり方
  localparam logic [1:0] IE_NONE = 2'd0, IE_RANGE = 2'd1, IE_ZERODIV = 2'd2;
endpackage
