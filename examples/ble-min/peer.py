# The other device of ble-min, in Bumble (google/bumble), on the radio of
# ../ble-common/zephyr_link.py: a GATT server that ble-min checks against:
# - its name "Bumble ble-min peer" and the Battery Service in its
#   advertisement;
# - the Battery Service, whose Battery Level it notifies once a second;
# - a vendor service with a characteristic that can be written and read.
# Runs until it is stopped. tools/check-native-sim.sh starts it.
#   python3 peer.py <port>

import asyncio
import sys

from bumble.core import AdvertisingData, UUID
from bumble.device import Device
from bumble.gatt import (
    GATT_BATTERY_LEVEL_CHARACTERISTIC,
    GATT_BATTERY_SERVICE,
    Characteristic,
    Service,
)
from bumble.hci import Address

from zephyr_link import open_zephyr_link

NAME = 'Bumble ble-min peer'
VENDOR_SERVICE = UUID('12345678-1234-5678-1234-56789abcdef0')
VENDOR_VALUE = UUID('12345678-1234-5678-1234-56789abcdef3')


async def main(port: int) -> None:
    controller = await open_zephyr_link(port)
    # A random static address: the central must connect with the type that
    # it saw in the advertisement.
    device = Device.with_hci(NAME, Address('F0:F1:F2:F3:F4:F5'), controller, controller)

    battery_level = Characteristic(
        GATT_BATTERY_LEVEL_CHARACTERISTIC,
        Characteristic.Properties.READ | Characteristic.Properties.NOTIFY,
        Characteristic.READABLE,
        bytes([100]),
    )
    device.add_service(Service(GATT_BATTERY_SERVICE, [battery_level]))
    device.add_service(
        Service(
            VENDOR_SERVICE,
            [
                Characteristic(
                    VENDOR_VALUE,
                    Characteristic.Properties.READ | Characteristic.Properties.WRITE,
                    Characteristic.READABLE | Characteristic.WRITEABLE,
                    b'',
                )
            ],
        )
    )

    device.advertising_data = bytes(
        AdvertisingData(
            [
                (AdvertisingData.FLAGS, bytes([0x06])),
                (
                    AdvertisingData.COMPLETE_LIST_OF_16_BIT_SERVICE_CLASS_UUIDS,
                    bytes(GATT_BATTERY_SERVICE),
                ),
                # Not in the scan response: Bumble 0.0.236's controller sends
                # the advertising data as the scan response too.
                (AdvertisingData.COMPLETE_LOCAL_NAME, NAME.encode()),
            ]
        )
    )
    await device.power_on()
    await device.start_advertising(auto_restart=True)
    print(f'peer: advertising, HCI for Zephyr on 127.0.0.1:{port}', flush=True)

    level = 100
    while True:
        await asyncio.sleep(1)
        level = level - 1 if level > 0 else 100
        await device.notify_subscribers(battery_level, bytes([level]))


if __name__ == '__main__':
    asyncio.run(main(int(sys.argv[1])))
