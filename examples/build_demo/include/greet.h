/** @file
 *  The greeting the example's program prints. */
#ifndef GREET_H
#define GREET_H

/** The greeting for a number of readers.
 *  @param readers how many read it
 *  @return the text, which the caller does not free */
const char *greet(int readers);

#endif
