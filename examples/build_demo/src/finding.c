/* A source clang-tidy reports: the semicolon ends the condition, so the
 * line below it runs whatever x is. */
int finding(int x) {
  if (x == 1);
    return 2;
  return 0;
}
