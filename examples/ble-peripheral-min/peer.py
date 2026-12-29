# The other device of ble-peripheral-min, in Bumble (google/bumble), on the
# radio of ../ble-common/zephyr_link.py: a central that finds the Qt
# peripheral by its service in the advertisement, connects, and then:
# - writes "written by bumble" to the value characteristic;
# - subscribes to its notifications, and writes the first one it gets to
#   the echo characteristic;
# - reads the value characteristic and the user description of the info
#   characteristic, and writes "read:<value>|<description>" to the echo
#   characteristic;
# - disconnects.
# The Qt side checks what arrives. Runs until it is stopped.
# tools/check-native-sim.sh starts it.
#   python3 peer.py <port>

import asyncio
import sys

from bumble.core import UUID, AdvertisingData
from bumble.device import Device, Peer
from bumble.gatt import GATT_CHARACTERISTIC_USER_DESCRIPTION_DESCRIPTOR
from bumble.hci import Address

from zephyr_link import open_zephyr_link

SERVICE = UUID('6e400001-0000-4000-8000-00805f9b34fb')
VALUE = UUID('6e400002-0000-4000-8000-00805f9b34fb')
ECHO = UUID('6e400003-0000-4000-8000-00805f9b34fb')
INFO = UUID('6e400004-0000-4000-8000-00805f9b34fb')


async def main(port: int) -> None:
    controller = await open_zephyr_link(port)
    device = Device.with_hci('Bumble central', Address('F0:F1:F2:F3:F4:F6'), controller, controller)
    await device.power_on()

    found = asyncio.get_running_loop().create_future()

    def on_advertisement(advertisement):
        uuids = advertisement.data.get(
            AdvertisingData.COMPLETE_LIST_OF_128_BIT_SERVICE_CLASS_UUIDS) or []
        if SERVICE in uuids and not found.done():
            found.set_result(advertisement.address)

    device.on('advertisement', on_advertisement)
    await device.start_scanning()
    address = await found
    await device.stop_scanning()
    print(f'peer: connecting to {address}', flush=True)
    connection = await device.connect(address)
    peer = Peer(connection)
    await peer.discover_all()
    service = peer.get_services_by_uuid(SERVICE)[0]
    value = service.get_characteristics_by_uuid(VALUE)[0]
    echo = service.get_characteristics_by_uuid(ECHO)[0]
    info = service.get_characteristics_by_uuid(INFO)[0]

    await peer.write_value(value, b'written by bumble', with_response=True)
    notified = asyncio.get_running_loop().create_future()
    await peer.subscribe(value, lambda v: notified.done() or notified.set_result(bytes(v)))
    await peer.write_value(echo, await notified, with_response=True)

    read = bytes(await peer.read_value(value))
    description = info.get_descriptor(GATT_CHARACTERISTIC_USER_DESCRIPTION_DESCRIPTOR)
    text = bytes(await peer.read_value(description))
    await peer.write_value(echo, b'read:' + read + b'|' + text, with_response=True)

    print('peer: done, disconnecting', flush=True)
    await connection.disconnect()
    await asyncio.get_running_loop().create_future()


if __name__ == '__main__':
    asyncio.run(main(int(sys.argv[1])))
