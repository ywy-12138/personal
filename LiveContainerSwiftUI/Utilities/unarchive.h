#import <Foundation/Foundation.h>

/* Unpacks an archive into a folder, refusing entries that could
 * write outside it. Returns 0 where it worked, 1 where it did
 * not, and 2 where a limit below stopped it. */
extern int extract(NSString* fileToExtract, NSString* extractionPath, NSProgress* progress);

/* The same, with a ceiling on the unpacked total and on the
 * entry count, for archives whose size is not trusted the way
 * an IPA's is: a limit of 0 or less is no limit. The ceilings
 * are read from the headers first, so an archive over them is
 * refused before anything is written, and kept while writing,
 * so headers that understate their entries stop partway
 * instead of filling the disk. */
extern int extractWithLimits(NSString* fileToExtract, NSString* extractionPath, NSProgress* progress,
                             int64_t maxTotalSize, int64_t maxEntries);
