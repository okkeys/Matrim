#include <unistd.h>
#include <initializer_list>
#include "licut_io.h"
int main() {
    int descriptors[2];
    if (pipe(descriptors)) return 1;
    LicutIO reference(descriptors[1]);
    for (unsigned int command : {2U, 0U, 1U}) {
        LicutIO::SetFixedNoiseStart(12345);
        if (reference.SendCmd_MoveCut(command, 404, 808) != 14) return 2;
        unsigned char packet[14];
        if (read(descriptors[0], packet, sizeof(packet)) != sizeof(packet)) return 3;
        if (write(STDOUT_FILENO, packet, sizeof(packet)) != sizeof(packet)) return 4;
    }
    close(descriptors[0]); close(descriptors[1]);
}
