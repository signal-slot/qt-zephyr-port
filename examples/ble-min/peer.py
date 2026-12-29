# The other device of ble-min, in Bumble (google/bumble): two simulated LE
# controllers on one link. The first is served over HCI on a TCP port, for
# Zephyr's HCI driver on native_sim (--bt-dev=127.0.0.1:<port>); the second
# belongs to a Bumble device in this process, a GATT server that ble-min
# checks against:
# - its name "Bumble ble-min peer" and the Battery Service in its
#   advertisement;
# - the Battery Service, whose Battery Level it notifies once a second;
# - a vendor service with a characteristic that can be written and read.
# Runs until it is stopped. tools/check-native-sim.sh starts it.
#   python3 peer.py <port>
# BUMBLE_LOGLEVEL=DEBUG logs every HCI packet (default: WARNING).

import asyncio
import sys

import bumble.logging

from bumble.controller import Controller
from bumble.core import AdvertisingData, UUID
from bumble.device import Device
from bumble.gatt import (
    GATT_BATTERY_LEVEL_CHARACTERISTIC,
    GATT_BATTERY_SERVICE,
    Characteristic,
    Service,
)
from bumble.hci import Address, LeFeatureMask
from bumble.link import LocalLink
from bumble.transport import open_transport

NAME = 'Bumble ble-min peer'
VENDOR_SERVICE = UUID('12345678-1234-5678-1234-56789abcdef0')
VENDOR_VALUE = UUID('12345678-1234-5678-1234-56789abcdef3')


async def main(port: int) -> None:
    link = LocalLink()
    transport = await open_transport(f'tcp-server:127.0.0.1:{port}')
    zephyr = Controller('zephyr', host_source=transport.source, host_sink=transport.sink, link=link)
    # Bumble 0.0.236's controller reports advertisements as extended reports
    # whenever it has the feature LE Extended Advertising, also to a host
    # that scans with the legacy commands, as Zephyr does by default
    # (without CONFIG_BT_EXT_ADV); Zephyr has not enabled those events and
    # drops them. Without the feature it sends the legacy reports, as a
    # controller without it does.
    # It also has the features LE 2M PHY and LE Coded PHY, but no handler of
    # LE Set PHY, which Zephyr sends after connecting when it sees them
    # (CONFIG_BT_AUTO_PHY_UPDATE); its answer to a command it does not know
    # is lost for a command that is answered with a Command Status, so
    # Zephyr waits 10 s and stops on an assert.
    zephyr.le_features &= ~(
        LeFeatureMask.LE_EXTENDED_ADVERTISING
        | LeFeatureMask.LE_2M_PHY
        | LeFeatureMask.LE_CODED_PHY
    )
    controller = Controller('peer', link=link)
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
    bumble.logging.setup_basic_logging('WARNING')
    asyncio.run(main(int(sys.argv[1])))
