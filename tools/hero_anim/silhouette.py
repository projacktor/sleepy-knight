from PIL import Image, ImageDraw
import numpy as np


def components(image):
    mask = image.getchannel('A').point(lambda value: 255 if value else 0)
    labels = []
    while bbox := mask.getbbox():
        y = bbox[1]
        x = int(np.flatnonzero(np.asarray(mask)[y])[0])
        ImageDraw.floodfill(mask, (x, y), 128)
        component = mask.point(lambda value: 255 if value == 128 else 0)
        labels.append((component.histogram()[255], component))
        mask.paste(0, mask=component)
    return sorted(labels, key=lambda item: -item[0])


def count_components8(image):
    runs = []
    parents = []

    def root(node):
        while node != parents[node]:
            parents[node] = parents[parents[node]]
            node = parents[node]
        return node

    for row in np.asarray(image.getchannel('A')) > 0:
        edges = np.flatnonzero(np.diff(row, prepend=False, append=False))
        previous, runs = runs, []
        for start, end in edges.reshape(-1, 2):
            label = len(parents)
            parents.append(label)
            for left, right, neighbor in previous:
                if left <= end and right >= start:
                    parents[root(neighbor)] = label
            runs.append((start, end, label))
    return sum(i == parent for i, parent in enumerate(parents))


def attached_body(image):
    body, *detached = components(image)
    if any(area > 80 for area, _ in detached):
        raise ValueError('An entire cutout may have detached: inspect the rig before rendering')
    result = Image.new('RGBA', image.size)
    result.paste(image, mask=body[1])
    return result, len(detached)
