#include "greet.h"

const char* greeting(int readers) { return readers == 1 ? "hello" : "hello, all"; }
