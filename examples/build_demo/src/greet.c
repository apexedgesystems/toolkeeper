#include "greet.h"

const char *greet(int readers) {
  if (readers > 1) {
    return "hello, all";
  }
  return "hello, world";
}
